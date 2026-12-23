import AppKit
import AsteralBrand
import AVFoundation
import Speech
import SwiftUI

/// Speak instead of type. The recording stays on this Mac: Whisper writes it down when it's installed (Settings →
/// Agent → Video), else macOS's own on-device speech recognition. The audio is deleted right after.
@MainActor
final class Dictation: ObservableObject {
    enum State: Equatable { case idle, recording(Date), writing, failed(String) }
    @Published private(set) var state: State = .idle
    private var recorder: AVAudioRecorder?
    private var file: URL?
    private(set) static weak var active: Dictation?

    /// The app's Info.plist says what the microphone is for; without that macOS would end the app.
    static var available: Bool { Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil }

    func start() async {
        guard Self.available else { state = .failed("Dictation works in the built app only."); return }
        Self.active?.cancel()
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            state = .failed("Asteral Code may not use the microphone. Allow it in System Settings → Privacy & Security → Microphone.")
            return
        }
        let url = CodePaths.dir(CodePaths.data.appendingPathComponent("dictation", isDirectory: true)).appendingPathComponent("\(UUID().uuidString).wav")
        do {
            let r = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                                                             AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
            // Five minutes at most, so a forgotten recording ends by itself.
            guard r.record(forDuration: 300) else { throw CocoaError(.fileWriteUnknown) }
            recorder = r; file = url
            Self.active = self
            state = .recording(Date())
        } catch { state = .failed("The microphone couldn't be started.") }
    }

    /// Stops and returns what was said.
    func finish(whisperModel: String) async -> String? {
        guard case .recording = state, let file else { return nil }
        recorder?.stop(); recorder = nil; self.file = nil
        state = .writing
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let text = VideoTools.hasWhisper(whisperModel) && VideoTools.hasFFmpeg ? try await Self.whisper(file, model: whisperModel) : try await Self.onDevice(file)
            state = text.isEmpty ? .failed("Nothing was heard.") : .idle
            return text.isEmpty ? nil : text
        } catch {
            state = .failed(error.localizedDescription)
            return nil
        }
    }

    func cancel() {
        recorder?.stop(); recorder = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        state = .idle
    }

    struct Problem: LocalizedError { let message: String; var errorDescription: String? { message } }

    nonisolated static func whisper(_ wav: URL, model: String) async throws -> String {
        try await Task.detached {
            let dir = wav.deletingLastPathComponent().appendingPathComponent(wav.deletingPathExtension().lastPathComponent, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let r = try Workspace.run(VideoTools.whisper.path, [wav.path, "--model", model, "--model_dir", VideoTools.modelsFolder.path, "--output_format", "txt",
                                                                "--output_dir", dir.path, "--fp16", "False", "--verbose", "False"], env: VideoTools.environment, timeout: 600)
            let out = dir.appendingPathComponent(wav.deletingPathExtension().lastPathComponent + ".txt")
            guard r.status == 0, let t = try? String(contentsOf: out, encoding: .utf8) else { throw Problem(message: "Whisper couldn't write that down.") }
            return clean(t)
        }.value
    }

    /// One paragraph, without Whisper's "[MUSIC]" and "(silence)" lines.
    nonisolated static func clean(_ t: String) -> String {
        t.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: #"^[\[\(][^\]\)]*[\]\)]$"#, options: .regularExpression) == nil }.joined(separator: " ")
    }

    private static func onDevice(_ file: URL) async throws -> String {
        let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw Problem(message: "Allow Asteral Code in System Settings → Privacy & Security → Speech Recognition.") }
        guard let r = SFSpeechRecognizer(), r.supportsOnDeviceRecognition else {
            throw Problem(message: "This Mac can't write down your language by itself. Install Whisper in Settings → Agent → Video.")
        }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true // never Apple's servers
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        return try await withCheckedThrowingContinuation { c in
            var answered = false
            r.recognitionTask(with: request) { result, error in
                guard !answered else { return }
                if let result, result.isFinal { answered = true; c.resume(returning: result.bestTranscription.formattedString) }
                else if let error { answered = true; c.resume(throwing: (error as NSError).code == 1110 ? Problem(message: "Nothing was heard.") : error) }
            }
        }
    }
}

/// The microphone in a message box: click, speak, click again. What you said is added to the box for you to check.
struct DictationButton: View {
    @Binding var text: String
    @StateObject private var d = Dictation()
    @EnvironmentObject var settings: CodeSettings

    var body: some View {
        HStack(spacing: 5) {
            switch d.state {
            case .recording(let start):
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(Elapsed.text(max(0, ctx.date.timeIntervalSince(start)))).font(Typo.caption).monospacedDigit().foregroundStyle(Palette.roseInk)
                }
            case .writing: ProgressView().controlSize(.mini)
            case .failed(let why): Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(Palette.roseInk).help(why).accessibilityLabel(why)
            case .idle: EmptyView()
            }
            Button {
                Task {
                    if case .recording = d.state {
                        if let t = await d.finish(whisperModel: settings.whisperModel) { text += (text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n") ? "" : " ") + t }
                    } else { await d.start() }
                }
            } label: {
                let on = if case .recording = d.state { true } else { false }
                Image(systemName: on ? "stop.fill" : "mic").font(.system(size: on ? 10 : 13)).foregroundStyle(on ? Palette.roseInk : Palette.ink2)
                    .frame(width: 26, height: 26).background(Circle().fill(on ? Palette.rose : .clear)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(d.state == .writing)
            .help("Dictate. Speech is written down on this Mac.").accessibilityLabel("Dictate")
        }
        .onDisappear { d.cancel() }
    }
}
