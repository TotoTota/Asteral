import Accelerate
import AppKit
import AVFoundation
import WebKit

/// What a motion design declares through `motion.setup`.
struct MotionInfo {
    struct Scene { let name: String; let start: Double; let end: Double }
    var duration: Double
    var fps: Int
    var scenes: [Scene]
    var width: Int
    var height: Int
    var loop: Bool
    var hasRender: Bool
    var errors: [String]

    init?(json: String) {
        guard let d = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        duration = (d["duration"] as? Double) ?? Double(d["duration"] as? Int ?? 8)
        fps = (d["fps"] as? Int) ?? 30
        scenes = (d["scenes"] as? [[String: Any]] ?? []).compactMap { s in
            guard let name = s["name"] as? String, let a = (s["start"] as? NSNumber)?.doubleValue, let b = (s["end"] as? NSNumber)?.doubleValue else { return nil }
            return Scene(name: name, start: a, end: b)
        }
        let size = (d["size"] as? [NSNumber])?.map(\.intValue) ?? [1920, 1080]
        width = size.first ?? 1920
        height = size.count > 1 ? size[1] : 1080
        loop = d["loop"] as? Bool ?? false
        hasRender = d["hasRender"] as? Bool ?? false
        errors = (d["errors"] as? [[String: Any]] ?? []).map { "at \($0["t"] ?? 0)s: \($0["message"] ?? "")" }
    }

    func scene(at t: Double) -> String { (scenes.first { t >= $0.start && t < $0.end } ?? scenes.last)?.name ?? "" }
}

/// Motion designs: frame-exact rendering through the motion kit's clock, the motion inspection, contact sheets and
/// a motion-path picture for the model, and video export with Apple's AVFoundation (no other tools).
extension DesignRenderer {
    /// Loads a motion design paused, with only the stage showing. Returns what it declares, or nil if the kit didn't load.
    func motionLoad(_ design: DesignProject, transparent: Bool = false) async -> MotionInfo? {
        webView.setValue(!transparent, forKey: "drawsBackground")
        let (w, h) = Self.declaredSize(design)
        await load(design, width: CGFloat(w), height: CGFloat(h), fragment: "capture=0&motion-render")
        _ = try? await webView.callAsyncJavaScript("if (document.fonts) await document.fonts.ready; await new Promise(r => setTimeout(r, 40)); return 1",
                                                   arguments: [:], in: nil, contentWorld: .page)
        guard let json = await eval("window.motion && motion.info ? JSON.stringify(motion.info()) : null") as? String,
              let info = MotionInfo(json: json) else { return nil }
        if info.width != w || info.height != h {
            resize(CGFloat(info.width), CGFloat(info.height))
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        return info
    }

    /// The stage size written in index.html (data-size), before the page runs.
    nonisolated static func declaredSize(_ design: DesignProject) -> (Int, Int) {
        let html = (try? String(contentsOf: design.entry, encoding: .utf8)) ?? ""
        if let r = html.range(of: #"class="stage"[^>]*data-size="(\d+)x(\d+)""#, options: .regularExpression) ?? html.range(of: #"data-size="(\d+)x(\d+)"[^>]*class="stage""#, options: .regularExpression) {
            let nums = html[r].split { !$0.isNumber }.compactMap { Int($0) }.filter { $0 >= 100 }
            if nums.count >= 2 { return (nums[0], nums[1]) }
        }
        return DesignKind.motion.frameSize
    }

    func motionSeek(_ t: Double) async { _ = await eval("motion.seek(\(t)); 1") }

    /// One frame at time t, as rendered (at the screen's backing scale).
    func motionFrame(at t: Double) async -> CGImage? {
        await motionSeek(t)
        return await snapshot()?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // MARK: Inspection

    /// Plays the piece frame by frame and returns the motion report for the model, with how many issues it found.
    /// Blocks are ingredients: a script that only calls blocks (with new text) has no motion of its own.
    static func blocksOnly(_ design: DesignProject) -> String? {
        guard let js = try? String(contentsOf: design.folder.appendingPathComponent("script.js"), encoding: .utf8), js.contains("blocks") else { return nil }
        let code = js.replacingOccurrences(of: #"//[^\n]*|/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        let own = ["tween(", "track(", "envelope(", "set(", "lerp(", "progress("].reduce(0) { $0 + code.components(separatedBy: $1).count - 1 }
        let used = MotionBlocks.names.filter { code.range(of: #"\b\#($0)\s*\("#, options: .regularExpression) != nil }.count
        guard used >= 2, own < 6 else { return nil }
        return "- [custom] The piece is assembled from motion blocks (\(used) used) with almost no motion of your own (\(own) tween/track/set calls). Blocks are ingredients: write the hero moment, the scene transitions and the camera yourself with tween, track and set, specific to this concept."
    }

    func motionInspect(_ design: DesignProject) async -> (report: String, issues: Int) {
        guard let info = await motionLoad(design) else {
            var lines = ["The motion kit didn't load. index.html must keep its scripts in order: asteral-runtime.js, asteral-motion.js, script.js."]
            if !consoleErrors.isEmpty { lines.append("Console errors:\n" + consoleErrors.prefix(8).map { "- " + $0 }.joined(separator: "\n")) }
            return (lines.joined(separator: "\n"), 1)
        }
        var lines: [String] = []
        var count = 0
        // The beat sheet: the plan inspect compares against.
        var beats: Any = []
        let beatsURL = design.folder.appendingPathComponent("beats.json")
        if let data = try? Data(contentsOf: beatsURL) {
            if let obj = try? JSONSerialization.jsonObject(with: data) {
                beats = (obj as? [String: Any])?["beats"] ?? (obj as? [Any] ?? [])
                if (beats as? [Any])?.isEmpty ?? true { lines.append("- beats.json has no beats: list every beat with at, target, move, ease and duration."); count += 1 }
            } else { lines.append("- beats.json isn't valid JSON."); count += 1 }
        } else { lines.append("- beats.json is missing: write the beat sheet (concept, principles, scenes, beats) before animating."); count += 1 }
        let beatsJSON = (try? JSONSerialization.data(withJSONObject: beats)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        let json = await eval("JSON.stringify(motion.__inspect(\(beatsJSON)))") as? String ?? ""
        let r = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        let scenes = info.scenes.map { "\($0.name) \(Self.fmt($0.start))–\(Self.fmt($0.end))s" }.joined(separator: ", ")
        var head = "Played \(Self.fmt(info.duration))s at \(info.fps) fps, \(info.width)×\(info.height)"
        head += info.scenes.isEmpty ? ", no scenes declared" : ", \(info.scenes.count) scene\(info.scenes.count == 1 ? "" : "s") (\(scenes))"
        head += ", \(r["elements"] as? Int ?? 0) elements checked over \(r["samples"] as? Int ?? 0) frames."
        if info.scenes.isEmpty { lines.append("- No scenes in motion.setup: list them ({ name, start, end }) so the timeline and checks can use them."); count += 1 }
        let errors = (r["errors"] as? [[String: Any]] ?? []).map { "at \($0["t"] ?? 0)s: \($0["message"] ?? "")" }
        if !errors.isEmpty { lines.append("Script errors in render(t):\n" + errors.prefix(6).map { "- " + $0 }.joined(separator: "\n")); count += errors.count }
        let console = consoleErrors.filter { !$0.contains("motion render(t) failed") }
        if !console.isEmpty { lines.append("Console errors:\n" + console.prefix(6).map { "- " + $0 }.joined(separator: "\n")); count += console.count }
        if let note = Self.blocksOnly(design) { lines.append(note); count += 1 }
        let issues = r["issues"] as? [[String: Any]] ?? []
        if !issues.isEmpty {
            lines.append("Issues, in time order:\n" + issues.prefix(30).map { i in
                let t = (i["t"] as? NSNumber)?.doubleValue ?? 0
                let scene = (i["scene"] as? String).flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
                return "- \(Self.fmt(t))s\(scene) [\(i["kind"] as? String ?? "")] \(i["text"] as? String ?? "")"
            }.joined(separator: "\n"))
            count += issues.count
        }
        return (([head] + (lines.isEmpty ? ["No motion issues found."] : lines)).joined(separator: "\n"), count)
    }

    nonisolated static func fmt(_ t: Double) -> String { String(format: "%.2f", t) }

    // MARK: Pictures for the model

    /// Contact sheets (frames across every scene, labelled) and a motion-path picture, saved in the design's
    /// .asteral/screens folder. With `times`, single larger frames at those moments instead.
    func motionPictures(_ design: DesignProject, times only: [Double]? = nil) async -> [String] {
        guard let info = await motionLoad(design) else { return [] }
        let dir = CodePaths.dir(design.folder.appendingPathComponent(".asteral/screens", isDirectory: true))
        var images: [(String, NSImage)] = []
        if let only, !only.isEmpty {
            for t in only.prefix(6) {
                let tt = min(max(0, t), info.duration)
                guard let cg = await motionFrame(at: tt) else { continue }
                let label = "\(Self.fmt(tt))s · \(info.scene(at: tt))"
                images.append(("motion-\(Self.fmt(tt))s", Self.sheet([(cg, label)], columns: 1, thumbWidth: 1280, aspect: Double(info.height) / Double(info.width))))
            }
        } else {
            var times: [Double] = []
            if info.scenes.isEmpty {
                times = (0..<12).map { (Double($0) + 0.5) / 12 * info.duration }
            } else {
                let fracs: [Double] = info.scenes.count > 6 ? [0.35, 0.9] : info.scenes.count > 4 ? [0.2, 0.55, 0.92] : [0.12, 0.38, 0.66, 0.92]
                for s in info.scenes { for f in fracs { times.append(s.start + (s.end - s.start) * f) } }
            }
            var frames: [(CGImage, String)] = []
            for t in times.prefix(24) {
                if let cg = await motionFrame(at: t) { frames.append((cg, "\(Self.fmt(t))s · \(info.scene(at: t))")) }
            }
            let aspect = Double(info.height) / Double(info.width)
            let perSheet = aspect > 1.2 ? 8 : 12
            for (n, start) in stride(from: 0, to: frames.count, by: perSheet).enumerated() {
                let chunk = Array(frames[start..<min(frames.count, start + perSheet)])
                images.append(("motion-sheet-\(n + 1)", Self.sheet(chunk, columns: aspect > 1.2 ? 4 : 4, thumbWidth: aspect > 1.2 ? 300 : 470, aspect: aspect)))
            }
            // Motion paths: every travelling element's path over the whole piece, drawn over the poster frame.
            _ = await eval("motion.__inspect([]); 1")
            let poster = (await eval("motion.poster()") as? Double) ?? info.duration / 2
            await motionSeek(poster)
            if let drawn = await eval("motion.__overlayPaths()") as? Int, drawn > 0, let img = await snapshot() {
                images.append(("motion-paths", img))
            }
            _ = await eval("motion.__removeOverlay(); 1")
        }
        var paths: [String] = []
        for (label, img) in images {
            guard let path = Attachments.save(img) else { continue }
            let dest = dir.appendingPathComponent("\(label).png")
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.moveItem(atPath: path, toPath: dest.path)
            paths.append(dest.path)
        }
        return paths
    }

    /// A grid of frames with their labels underneath.
    nonisolated static func sheet(_ frames: [(CGImage, String)], columns: Int, thumbWidth: Double, aspect: Double) -> NSImage {
        let cols = max(1, min(columns, frames.count))
        let rows = Int(ceil(Double(frames.count) / Double(cols)))
        let gap = 12.0, band = 30.0
        let tw = thumbWidth, th = (thumbWidth * aspect).rounded()
        let size = NSSize(width: gap + Double(cols) * (tw + gap), height: gap + Double(rows) * (th + band + gap))
        return NSImage(size: size, flipped: true) { _ in
            NSColor(srgbRed: 0.93, green: 0.92, blue: 0.89, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.interpolationQuality = .high
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                                                        .foregroundColor: NSColor(srgbRed: 0.23, green: 0.18, blue: 0.37, alpha: 1)]
            for (i, (cg, label)) in frames.enumerated() {
                let x = gap + Double(i % cols) * (tw + gap), y = gap + Double(i / cols) * (th + band + gap)
                // Flipped context: draw the image upright.
                ctx.saveGState()
                ctx.translateBy(x: x, y: y + th)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
                ctx.restoreGState()
                NSColor(white: 0, alpha: 0.12).setStroke()
                NSBezierPath(rect: NSRect(x: x, y: y, width: tw, height: th)).stroke()
                (label as NSString).draw(at: NSPoint(x: x + 2, y: y + th + 6), withAttributes: attrs)
            }
            return true
        }
    }
}

/// Video export: every frame rendered at its exact time, optional motion blur (several moments per frame,
/// averaged), encoded with AVFoundation. H.264 and HEVC MP4 for sharing, ProRes 4444 MOV (with alpha when the stage
/// background is transparent) for editing.
@MainActor
enum MotionExport {
    enum Codec: String, CaseIterable, Identifiable {
        case h264, hevc, prores
        var id: String { rawValue }
        var title: String {
            switch self {
            case .h264: return "MP4 (H.264)"
            case .hevc: return "MP4 (HEVC)"
            case .prores: return "MOV (ProRes 4444, keeps transparency)"
            }
        }
        var ext: String { self == .prores ? "mov" : "mp4" }
        var fileType: AVFileType { self == .prores ? .mov : .mp4 }
        var av: AVVideoCodecType { switch self { case .h264: return .h264; case .hevc: return .hevc; case .prores: return .proRes4444 } }
    }

    /// Renders and encodes the whole piece. Returns nil on success, or what went wrong.
    static func export(_ design: DesignProject, to url: URL, codec: Codec, motionBlur: Bool, fps override: Int? = nil,
                       range: ClosedRange<Double>? = nil, renderer given: DesignRenderer? = nil,
                       progress: @escaping (Int, Int) -> Void = { _, _ in }) async -> String? {
        let renderer = given ?? DesignRenderer()
        guard let info = await renderer.motionLoad(design, transparent: codec == .prores) else {
            return "The motion kit didn't load; check index.html's scripts."
        }
        defer { renderer.webView.setValue(true, forKey: "drawsBackground") }
        let fps = override ?? info.fps
        let w = info.width - info.width % 2, h = info.height - info.height % 2
        let from = range?.lowerBound ?? 0, to = min(range?.upperBound ?? info.duration, info.duration)
        let count = max(1, Int(((to - from) * Double(fps)).rounded()))
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: codec.fileType) else { return "Couldn't create the video file." }
        var settings: [String: Any] = [AVVideoCodecKey: codec.av, AVVideoWidthKey: w, AVVideoHeightKey: h]
        if codec != .prores {
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: Int(Double(w * h * fps) * (codec == .h264 ? 0.22 : 0.14)),
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
            ]
            if codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            settings[AVVideoCompressionPropertiesKey] = compression
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                                   AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                                   AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        guard writer.canAdd(input) else { return "This Mac can't encode \(codec.title)." }
        writer.add(input)
        guard writer.startWriting() else { return writer.error?.localizedDescription ?? "Couldn't start writing the video." }
        writer.startSession(atSourceTime: .zero)

        let samples = motionBlur ? 5 : 1
        let shutter = 0.5 // 180°: blur over half a frame, centred on the frame's time
        var blur = BlurBuffers()
        for i in 0..<count {
            if Task.isCancelled { writer.cancelWriting(); return "Cancelled." }
            let t = from + Double(i) / Double(fps)
            guard let pool = adaptor.pixelBufferPool else { return "The encoder isn't ready." }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
            guard let pb = pbOut else { return "Out of memory for frames." }
            if samples == 1 {
                guard let cg = await renderer.motionFrame(at: t) else { return "Frame \(i + 1) didn't render." }
                draw(cg, into: pb, w: w, h: h)
            } else {
                var frames: [CGImage] = []
                for k in 0..<samples {
                    let st = t + (Double(k) / Double(samples - 1) - 0.5) * shutter / Double(fps)
                    if let cg = await renderer.motionFrame(at: min(max(0, st), info.duration)) { frames.append(cg) }
                }
                guard !frames.isEmpty else { return "Frame \(i + 1) didn't render." }
                blur.average(frames, into: pb, w: w, h: h)
            }
            while !input.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 2_000_000) }
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))) else {
                return writer.error?.localizedDescription ?? "The encoder refused frame \(i + 1)."
            }
            progress(i + 1, count)
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed ? nil : (writer.error?.localizedDescription ?? "The video didn't finish writing.")
    }

    nonisolated static func context(_ data: UnsafeMutableRawPointer?, w: Int, h: Int, bytesPerRow: Int) -> CGContext? {
        CGContext(data: data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    static func draw(_ cg: CGImage, into pb: CVPixelBuffer, w: Int, h: Int) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = context(CVPixelBufferGetBaseAddress(pb), w: w, h: h, bytesPerRow: CVPixelBufferGetBytesPerRow(pb)) else { return }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// Averages several renders of nearby moments: real motion blur, computed with Accelerate.
    struct BlurBuffers {
        var bytes: [UInt8] = []
        var sum: [Float] = []
        var tmp: [Float] = []

        mutating func average(_ frames: [CGImage], into pb: CVPixelBuffer, w: Int, h: Int) {
            CVPixelBufferLockBaseAddress(pb, [])
            defer { CVPixelBufferUnlockBaseAddress(pb, []) }
            let bpr = CVPixelBufferGetBytesPerRow(pb), n = bpr * h
            if bytes.count != n { bytes = [UInt8](repeating: 0, count: n); sum = [Float](repeating: 0, count: n); tmp = sum }
            vDSP_vclr(&sum, 1, vDSP_Length(n))
            for cg in frames {
                bytes.withUnsafeMutableBytes { raw in
                    guard let ctx = MotionExport.context(raw.baseAddress, w: w, h: h, bytesPerRow: bpr) else { return }
                    ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
                    ctx.interpolationQuality = .high
                    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
                vDSP_vfltu8(bytes, 1, &tmp, 1, vDSP_Length(n))
                vDSP_vadd(sum, 1, tmp, 1, &sum, 1, vDSP_Length(n))
            }
            var scale = 1 / Float(frames.count)
            vDSP_vsmul(sum, 1, &scale, &sum, 1, vDSP_Length(n))
            guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
            vDSP_vfixru8(sum, 1, base.assumingMemoryBound(to: UInt8.self), 1, vDSP_Length(n))
        }
    }
}
