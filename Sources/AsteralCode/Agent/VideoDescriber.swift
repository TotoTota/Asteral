import AppKit
import CryptoKit
import Foundation

/// The settings describe_video uses (Settings → Video): frame budget, resolution, chunk size.
struct VideoSettings: Equatable {
    var frameBudget = 60
    var edge = 448
    var detailEdge = 768
    var chunkSize = 8
    var overlap = 1
    /// ffmpeg scene-change score that counts as a meaningful change (0…1).
    var sceneThreshold = 0.3
    /// A frame at least this often (seconds) through stretches with no scene change.
    var staticInterval = 2.0
    /// Frames whose perceptual hashes differ by this many bits or fewer are near-duplicates.
    var duplicateBits = 6
    var whisperModel = "base"

    /// Everything that changes which frames are picked (the frame cache key).
    func frameKey(detail: Bool) -> String { "e\(detail ? detailEdge : edge)-b\(frameBudget)-s\(Int(sceneThreshold * 100))-i\(Int(staticInterval * 10))-d\(duplicateBits)" }
    /// Plus chunking (the description cache key).
    func describeKey(detail: Bool) -> String { frameKey(detail: detail) + "-c\(chunkSize)o\(overlap)" }
}

/// FFmpeg and Whisper, from the original projects, installed on demand inside the Asteral folder by
/// scripts/install-video-tools.sh: FFmpeg compiled from the official ffmpeg.org source release, and OpenAI's own
/// openai-whisper package in a private Python environment, with the model from OpenAI's server.
enum VideoTools {
    static var folder: URL { CodePaths.root.appendingPathComponent("data/engines/video-tools", isDirectory: true) }
    static var modelsFolder: URL { CodePaths.root.appendingPathComponent("models/whisper", isDirectory: true) }
    static var ffmpeg: URL { folder.appendingPathComponent("ffmpeg") }
    static var ffprobe: URL { folder.appendingPathComponent("ffprobe") }
    static var whisper: URL { folder.appendingPathComponent("whisper-venv/bin/whisper") }
    /// The installer: the source folder's copy when there is one, else the copy inside Asteral Code.app (so the
    /// app works when only the two apps were copied somewhere).
    static var script: URL {
        let local = CodePaths.root.appendingPathComponent("scripts/install-video-tools.sh")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return Bundle.main.url(forResource: "install-video-tools", withExtension: "sh") ?? local
    }
    static func model(_ name: String) -> URL { modelsFolder.appendingPathComponent("\(name).pt") }
    static let models = ["tiny", "base", "small"]

    static var hasFFmpeg: Bool { FileManager.default.isExecutableFile(atPath: ffmpeg.path) && FileManager.default.isExecutableFile(atPath: ffprobe.path) }
    static func hasWhisper(_ model: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: whisper.path) && FileManager.default.fileExists(atPath: self.model(model).path)
    }

    /// HOME, temp and caches inside the Asteral folder for everything these tools run.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = folder.appendingPathComponent("home").path
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        env["HOME"] = home
        env["TMPDIR"] = CodePaths.root.appendingPathComponent("data/tmp").path + "/"
        env["XDG_CACHE_HOME"] = folder.appendingPathComponent("home/.cache").path
        env["NUMBA_CACHE_DIR"] = folder.appendingPathComponent("home/.cache/numba").path
        env["PYTHONPYCACHEPREFIX"] = folder.appendingPathComponent("home/.cache/pycache").path
        // Whisper reads audio with ffmpeg: ours, first on the path.
        env["PATH"] = folder.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        return env
    }

    /// Runs the install script; `progress` gets each "== step" line.
    static func install(whisperModel: String, progress: @escaping @MainActor (String) -> Void) async throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script.path, whisperModel]
        p.currentDirectoryURL = CodePaths.root
        var env = ProcessInfo.processInfo.environment
        env["ASTERAL_ROOT"] = CodePaths.root.path
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let collector = OutputCollector()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            collector.append(d)
            for line in String(decoding: d, as: UTF8.self).split(separator: "\n") where line.hasPrefix("== ") {
                let text = String(line.dropFirst(3))
                Task { @MainActor in progress(text) }
            }
        }
        try p.run()
        while p.isRunning { try await Task.sleep(nanoseconds: 300_000_000) }
        pipe.fileHandleForReading.readabilityHandler = nil
        guard p.terminationStatus == 0 else { throw failure("The install stopped: " + String(collector.text.suffix(600))) }
    }

    static func sha256(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 8 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func failure(_ s: String) -> NSError { NSError(domain: "video", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}

/// describe_video: a precise, chronological description of a video for as few tokens as possible.
///
/// 1. Frames, with no model: ffmpeg keeps scene changes plus one frame every 2 s through static stretches,
///    near-duplicates go (perceptual hash), frames are scaled to 448 px (768 with detail) and capped at the budget.
/// 2. Speech, if there's audio: Whisper, locally, with timestamps.
/// 3. Chunks of 8 frames (timestamps in text), overlapping by one frame, each described in its own request, so
///    images never pile up in a context.
/// 4. A final text-only pass turns the chunk notes and the transcript into one chronological description.
/// 5. Frames, transcript, chunk notes and the result are cached by the file's hash, so asking again is free.
struct VideoDescriber {
    struct Frame: Codable, Equatable { var time: Double; var file: String }
    struct Segment: Codable, Equatable { var start: Double; var end: Double; var text: String }

    /// What's cached for one video (data/code/video-cache/<hash>/meta.json).
    struct Cache: Codable {
        var duration: Double = 0
        var hasAudio = false
        var width = 0
        var height = 0
        var transcript: [Segment]?
        var frames: [String: [Frame]] = [:]
        var chunks: [String: [String]] = [:]
        var finals: [String: String] = [:]
    }

    struct Result {
        var text: String
        var frames: Int
        var chunks: Int
        var cached: Bool
        var modelRequests: Int
        var thumbnails: [String]
    }

    let settings: VideoSettings
    /// One vision request: images (file paths) and a prompt → the answer. Text-only for the final pass.
    let ask: (_ prompt: String, _ images: [String], _ maxTokens: Int) async throws -> String
    var progress: (String) -> Void = { _ in }

    static var cacheRoot: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("video-cache", isDirectory: true)) }

    static let chunkPrompt = "Describe only what changes or happens between these timestamps: people, objects, actions, on-screen text, camera movement. Say 'unclear' instead of guessing. Max 80 words."

    static func stamp(_ t: Double) -> String {
        let s = max(0, t)
        return String(format: "%02d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60))
    }

    // MARK: Pipeline

    func describe(_ video: URL, detail: Bool, question: String?, timeline: Bool, canSee: Bool = true) async throws -> Result {
        let fm = FileManager.default
        guard VideoTools.hasFFmpeg else {
            throw VideoTools.failure("Video tools aren't installed. Install them in Settings → Video (FFmpeg and Whisper, downloaded into the Asteral folder).")
        }
        progress("Reading the video…")
        let hash = try await Task.detached { try VideoTools.sha256(video) }.value
        let dir = Self.cacheRoot.appendingPathComponent(String(hash.prefix(24)), isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let metaURL = dir.appendingPathComponent("meta.json")
        var cache = (try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: metaURL))) ?? Cache()
        func save() { try? JSONEncoder().encode(cache).write(to: metaURL, options: .atomic) }
        let fkey = settings.frameKey(detail: detail), dkey = settings.describeKey(detail: detail)
        var requests = 0

        if cache.duration == 0 { try probe(video, into: &cache); save() }
        // 1. Frames.
        var frames = cache.frames[fkey] ?? []
        if frames.isEmpty || !frames.allSatisfy({ fm.fileExists(atPath: dir.appendingPathComponent($0.file).path) }) {
            progress("Picking frames…")
            frames = try await extractFrames(video, into: dir.appendingPathComponent(fkey, isDirectory: true), detail: detail)
                .map { Frame(time: $0.time, file: fkey + "/" + $0.file) }
            cache.frames[fkey] = frames
            save()
        }
        // 2. Speech.
        if cache.transcript == nil {
            if !cache.hasAudio {
                cache.transcript = []
            } else if VideoTools.hasWhisper(settings.whisperModel) {
                progress("Transcribing the speech…")
                cache.transcript = try await transcribe(video, in: dir) // nil when it failed: tried again next time
            }
            save()
        }
        let speechMissing = cache.transcript == nil
        let transcript = cache.transcript ?? []
        let cachedFinal = cache.finals[dkey]
        // 3–4. Chunks, one request each.
        let groups = Self.chunks(frames.count, size: settings.chunkSize, overlap: settings.overlap)
        var notes = cache.chunks[dkey] ?? []
        if !canSee {
            // No vision: only the speech can be described, and the answer says so.
            guard !transcript.isEmpty else {
                throw VideoTools.failure("Vision is off in Asteral, so the frames can't be looked at, and the video has no speech to transcribe. Turn on Vision input in Asteral's settings.")
            }
            let speech = transcript.map { "[\(Self.stamp($0.start))] \($0.text)" }.joined(separator: "\n")
            return Result(text: "Video \(video.lastPathComponent): \(Self.stamp(cache.duration)). Vision is off in Asteral, so only the speech is available:\n\n" + speech.trimmedMiddle(12_000),
                          frames: frames.count, chunks: 0, cached: true, modelRequests: 0, thumbnails: [])
        }
        if notes.count != groups.count {
            notes = []
            for (i, g) in groups.enumerated() {
                progress("Looking at part \(i + 1) of \(groups.count)…")
                let fs = g.map { frames[$0] }
                let list = fs.enumerated().map { "Frame \($0.offset + 1) at \(Self.stamp($0.element.time))" }.joined(separator: ", ")
                let prompt = "Video frames from \(Self.stamp(fs.first!.time)) to \(Self.stamp(fs.last!.time)), in order: \(list).\n\n" + Self.chunkPrompt
                let answer = try await ask(prompt, fs.map { dir.appendingPathComponent($0.file).path }, 220)
                requests += 1
                notes.append("[\(Self.stamp(fs.first!.time))–\(Self.stamp(fs.last!.time))] " + answer.trimmingCharacters(in: .whitespacesAndNewlines))
                // Saved as we go: an interrupted run picks up where it stopped.
                cache.chunks[dkey + "-partial"] = notes
                save()
            }
            cache.chunks[dkey] = notes
            cache.chunks.removeValue(forKey: dkey + "-partial")
            save()
        }
        // 5. Final pass: text only.
        var final = cachedFinal ?? ""
        if cachedFinal == nil {
            progress("Writing the description…")
            let speech = speechMissing ? "The video has sound, but its speech couldn't be transcribed." : transcript.isEmpty ? "No speech." : transcript.map { "[\(Self.stamp($0.start))] \($0.text)" }.joined(separator: "\n")
            let prompt = """
            These are notes on consecutive parts of one video (\(Self.stamp(cache.duration)) long), each with its time range, \
            and the transcript of its speech with timestamps. Write one precise chronological description of the whole \
            video: what happens, who and what appears, on-screen text, camera movement, and what is said, with timestamps \
            for the main moments. Don't repeat yourself where the notes overlap. Keep "unclear" where the notes are unsure; \
            don't invent anything.

            Notes:
            \(notes.joined(separator: "\n"))

            Transcript:
            \(speech.trimmedMiddle(12_000))
            """
            final = try await ask(prompt, [], 900).trimmingCharacters(in: .whitespacesAndNewlines)
            requests += 1
            // Not kept when the speech is missing, so installing Whisper later gives a full description.
            if !speechMissing { cache.finals[dkey] = final; save() }
        }
        var out = "Video \(video.lastPathComponent): \(Self.stamp(cache.duration)), \(cache.width)×\(cache.height), \(frames.count) frames in \(groups.count) parts, "
            + (transcript.isEmpty ? (speechMissing ? "speech not transcribed (Whisper isn't installed or failed)" : cache.hasAudio ? "no speech found" : "no audio") : "\(transcript.count) speech segments") + "."
        if requests == 0 { out += " (From the cache: no new model requests.)" }
        out += "\n\n" + final
        if timeline { out += "\n\nTimeline:\n" + notes.joined(separator: "\n") }
        if let q = question?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            out += "\n\nThe user asked: \(q). Answer from this description."
        }
        let thumbs = Array(frames.map { dir.appendingPathComponent($0.file).path }.enumerated().filter { $0.offset % max(1, frames.count / 6) == 0 }.prefix(6).map(\.element))
        return Result(text: out, frames: frames.count, chunks: groups.count, cached: requests == 0, modelRequests: requests, thumbnails: thumbs)
    }

    /// Frame indexes for each chunk: `size` frames, each chunk starting on the previous chunk's last frame(s).
    static func chunks(_ count: Int, size: Int, overlap: Int) -> [[Int]] {
        guard count > 0 else { return [] }
        let size = max(2, size), step = max(1, size - max(0, overlap))
        var out: [[Int]] = []
        var start = 0
        while true {
            let end = min(count, start + size)
            out.append(Array(start..<end))
            if end >= count { break }
            start += step
        }
        return out
    }

    // MARK: ffmpeg

    private func probe(_ video: URL, into cache: inout Cache) throws {
        let r = try Workspace.run(VideoTools.ffprobe.path, ["-v", "error", "-show_entries", "format=duration:stream=codec_type,width,height", "-of", "json", video.path],
                                  env: VideoTools.environment, timeout: 60)
        guard r.status == 0, let json = try? JSONSerialization.jsonObject(with: Data(r.text.utf8)) as? [String: Any] else {
            throw VideoTools.failure("This doesn't look like a video ffmpeg can read.")
        }
        cache.duration = Double((json["format"] as? [String: Any])?["duration"] as? String ?? "") ?? 0
        let streams = json["streams"] as? [[String: Any]] ?? []
        cache.hasAudio = streams.contains { $0["codec_type"] as? String == "audio" }
        if let v = streams.first(where: { $0["codec_type"] as? String == "video" }) {
            cache.width = v["width"] as? Int ?? 0; cache.height = v["height"] as? Int ?? 0
        }
        guard streams.contains(where: { $0["codec_type"] as? String == "video" }) else { throw VideoTools.failure("The file has no video stream.") }
    }

    /// Scene changes plus a frame every `staticInterval` seconds, scaled, then de-duplicated and capped.
    func extractFrames(_ video: URL, into dir: URL, detail: Bool) async throws -> [Frame] {
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let edge = detail ? settings.detailEdge : settings.edge
        let select = "select='isnan(prev_selected_t)+gt(scene\\,\(settings.sceneThreshold))+gte(t-prev_selected_t\\,\(settings.staticInterval))'"
        let scale = "scale='if(gte(iw\\,ih)\\,min(\(edge)\\,iw)\\,-2)':'if(gte(iw\\,ih)\\,-2\\,min(\(edge)\\,ih))'"
        let args = ["-hide_banner", "-nostdin", "-i", video.path, "-vf", "\(select),\(scale),showinfo", "-fps_mode", "vfr", "-q:v", "5",
                    dir.appendingPathComponent("f%05d.jpg").path]
        let r = try await Task.detached { try Workspace.run(VideoTools.ffmpeg.path, args, env: VideoTools.environment, timeout: 1800) }.value
        guard r.status == 0 else { throw VideoTools.failure("ffmpeg couldn't read the video: " + String(r.text.suffix(400))) }
        // showinfo prints each kept frame's time, in order.
        let times = r.text.components(separatedBy: "\n").filter { $0.contains("Parsed_showinfo") && $0.contains("pts_time:") }.compactMap { line -> Double? in
            guard let range = line.range(of: "pts_time:") else { return nil }
            return Double(line[range.upperBound...].prefix { "0123456789.-".contains($0) })
        }
        let files = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".jpg") }.sorted()
        var frames = zip(files, times).map { Frame(time: $0.1, file: $0.0) }
        // Near-duplicates go: a frame is kept when it differs enough from the last one kept.
        var kept: [Frame] = []
        var last: Signature?
        for (i, f) in frames.enumerated() {
            let sig = Self.signature(dir.appendingPathComponent(f.file))
            if let l = last, let sig, l.isNearDuplicate(of: sig, bits: settings.duplicateBits), i != frames.count - 1 {
                try? fm.removeItem(at: dir.appendingPathComponent(f.file)); continue
            }
            kept.append(f)
            if let sig { last = sig }
        }
        // The frame budget: evenly spread, first and last kept.
        if kept.count > settings.frameBudget, settings.frameBudget >= 2 {
            let n = settings.frameBudget
            let pick = Set((0..<n).map { Int((Double($0) * Double(kept.count - 1) / Double(n - 1)).rounded()) })
            for (i, f) in kept.enumerated() where !pick.contains(i) { try? fm.removeItem(at: dir.appendingPathComponent(f.file)) }
            kept = kept.enumerated().filter { pick.contains($0.offset) }.map(\.element)
        }
        frames = kept
        return frames
    }

    /// A frame's perceptual signature: a 64-bit difference hash (structure) and its average color (so two flat
    /// frames of different colors aren't taken for duplicates).
    struct Signature {
        var hash: UInt64
        var color: (Double, Double, Double)
        func isNearDuplicate(of o: Signature, bits: Int) -> Bool {
            let dc = abs(color.0 - o.color.0) + abs(color.1 - o.color.1) + abs(color.2 - o.color.2)
            return (hash ^ o.hash).nonzeroBitCount <= bits && dc < 24
        }
    }

    static func signature(_ url: URL) -> Signature? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        // 9×8 RGBA: brightness gradients for the hash, the mean for the color.
        var px = [UInt8](repeating: 0, count: 9 * 8 * 4)
        guard let ctx = CGContext(data: &px, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 36, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 9, height: 8))
        func luma(_ i: Int) -> Double { 0.299 * Double(px[i * 4]) + 0.587 * Double(px[i * 4 + 1]) + 0.114 * Double(px[i * 4 + 2]) }
        var hash: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 { hash = (hash << 1) | (luma(y * 9 + x) > luma(y * 9 + x + 1) ? 1 : 0) } }
        var sum = (0.0, 0.0, 0.0)
        for i in 0..<72 { sum.0 += Double(px[i * 4]); sum.1 += Double(px[i * 4 + 1]); sum.2 += Double(px[i * 4 + 2]) }
        return Signature(hash: hash, color: (sum.0 / 72, sum.1 / 72, sum.2 / 72))
    }

    // MARK: Whisper

    private func transcribe(_ video: URL, in dir: URL) async throws -> [Segment]? {
        let wav = dir.appendingPathComponent("audio.wav")
        let model = settings.whisperModel
        let r = try await Task.detached { () -> Workspace.Output in
            let env = VideoTools.environment
            let a = try Workspace.run(VideoTools.ffmpeg.path, ["-hide_banner", "-nostdin", "-y", "-i", video.path, "-vn", "-ac", "1", "-ar", "16000",
                                                               "-c:a", "pcm_s16le", wav.path], env: env, timeout: 1800)
            guard a.status == 0 else { return a }
            // OpenAI's Whisper, on the CPU (fp32), writing audio.json next to the frames.
            return try Workspace.run(VideoTools.whisper.path, [wav.path, "--model", model, "--model_dir", VideoTools.modelsFolder.path,
                                                               "--output_format", "json", "--output_dir", dir.path, "--fp16", "False",
                                                               "--verbose", "False", "--task", "transcribe"], env: env, timeout: 3600)
        }.value
        defer { try? FileManager.default.removeItem(at: wav) }
        let out = dir.appendingPathComponent("audio.json")
        guard r.status == 0, let data = try? Data(contentsOf: out), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (json["segments"] as? [[String: Any]] ?? []).compactMap { s -> Segment? in
            let text = (s["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // No real speech: empty, bracketed noise markers, or segments Whisper itself rates as silence.
            let silent = (s["no_speech_prob"] as? Double ?? 0) > 0.6 && (s["avg_logprob"] as? Double ?? 0) < -0.8
            guard !text.isEmpty, !silent, text.range(of: #"^[\[\(][^\]\)]*[\]\)]$"#, options: .regularExpression) == nil else { return nil }
            return Segment(start: s["start"] as? Double ?? 0, end: s["end"] as? Double ?? 0, text: text)
        }
    }
}
