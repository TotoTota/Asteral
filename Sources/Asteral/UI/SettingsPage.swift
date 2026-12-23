import AsteralBrand
import AppKit
import SwiftUI

struct SettingsPage: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Show Nova", isOn: $settings.showNova)
            } header: {
                Text("Appearance")
            } footer: {
                note("Nova reacts to the engine: napping, fetching, thinking, answering and tidying. She holds still when Reduce Motion is on.")
            }

            Section {
                Picker("Model", selection: $settings.modelChoice) {
                    ForEach(ModelChoice.allCases) { m in Text("\(ModelBrand.of(m.rawValue).title) · \(m.spec.displayName) · \(m.spec.variant)").tag(m) }
                }
                .disabled(app.isBusy)
            } header: {
                Text("Model")
            } footer: {
                note(modelExplanation)
            }

            Section {
                if settings.modelChoice.spec.splashSupported {
                    Picker("Engine", selection: $settings.engineChoice) {
                        ForEach(EngineChoice.allCases) { c in
                            Text(c == .auto ? "Auto (\(app.engineKind(for: c).title))" : c.title).tag(c)
                        }
                    }
                    .disabled(app.isBusy)
                } else {
                    // The choice doesn't apply here, so show what really runs.
                    LabeledContent("Engine", value: "llama.cpp (the only one for this model)")
                }
                Toggle("Keep the model loaded while idle", isOn: $settings.keepWarm)
                Toggle("Vision input (adds about \(MemoryPlanner.formatGiB(Double(settings.modelChoice.spec.projector.size) + 0.25 * MemoryPlanner.gib)))", isOn: $settings.vision)
                if let why = app.visionNote { note(why) }
                if app.engineKind == .llama {
                    Toggle("Read images on the CPU", isOn: $settings.visionOnCPU).disabled(!settings.vision)
                    note("Keeps the vision projector out of GPU memory (llama.cpp's --no-mmproj-offload). Each image takes longer to read; text runs at the same speed.")
                }
                Toggle("Start the engine when Asteral opens", isOn: $settings.startOnLaunch)
                if settings.modelChoice.spec.streamLayers > 0 {
                    Toggle(settings.modelChoice.spec.streamsDenseFFN ? "Move layers to the CPU when the model doesn't fit" : "Stream experts from the SSD when the model doesn't fit", isOn: $settings.streamExperts)
                }
            } header: {
                Text("Engine")
            } footer: {
                note(engineExplanation)
            }

            if settings.modelChoice.spec.splashSupported, app.engineKind == .splash || settings.engineChoice == .splash {
                Section {
                    LabeledContent("DFlash2 draft", value: "\(MemoryPlanner.formatGiB(settings.modelChoice.spec.splash?.draftBytes ?? 0)), always on")
                    if AppSettings.isApple9GPU, settings.modelChoice.spec.splash?.m4Copies.isEmpty == false {
                        Toggle("Use the copy made for M3 and M4 GPUs", isOn: $settings.m4Layout)
                        note("The same weights, with the formats these GPUs are slow at stored as Q4_K. Asteral makes it from your download the first time, in a few minutes; each takes 13 to 14 GB on the drive. Turn it off to compare with the original.")
                    }
                } header: {
                    Text("Splash")
                } footer: {
                    note(splashExplanation)
                }
            }

            if settings.modelChoice.spec.llamaDraft != nil, app.engineKind != .splash {
                Section {
                    Toggle("Speculative decoding with the \(settings.modelChoice.spec.draftLabel)", isOn: $settings.draftDecoding)
                } header: {
                    Text("Speed")
                } footer: {
                    note("A small draft model (DASLab's DSpark for Inkling 2 Mini, 0.40 GB; DASLab's DFlash-2 drafter for Muse Glimmer 1.5, 1.65 GB, which took it from 22 to 31 tokens per second on an M5 Pro) proposes several tokens at a time and the model checks them in one pass, so answers come faster with the same output. It needs about 0.9 GB more memory at 132K, or 2.4 GB with Muse Glimmer (counted in the memory plan) and is downloaded the first time it's used. Takes effect when the engine next starts.")
                }
            }

            Section {
                Toggle("Keep the KV cache on disk", isOn: $settings.kvDiskCache)
                LabeledContent("Disk cap") {
                    HStack {
                        Slider(value: $settings.kvCacheCapGB, in: 2...64, step: 1).frame(width: 220)
                        Text("\(Int(settings.kvCacheCapGB)) GB").monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                }
                .disabled(!settings.kvDiskCache)
                LabeledContent("In use") {
                    HStack {
                        Text(ByteCountFormatter.string(fromByteCount: app.kvSize, countStyle: .file)).monospacedDigit()
                        Button("Clear cache") { app.clearKVCache() }.disabled(app.kvSize == 0)
                    }
                }
            } header: {
                Text("KV cache on disk")
            } footer: {
                note("Long sessions resume quickly after an engine restart, a relaunch or a reboot. Stored in data/kvcache, keyed by engine, version, KV format and model; the least recently used conversations go first when the cap is reached. A full 132K context is about 4 GB. Changes apply when the engine next starts.")
            }

            Section {
                LabeledContent("Memory ceiling") {
                    HStack {
                        Slider(value: $settings.memoryCeilingGB, in: 12...max(13, (app.hardware.memoryGiB - 3).rounded()), step: 0.5)
                            .frame(width: 220)
                        Text(String(format: "%.1f GB", settings.memoryCeilingGB)).monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                }
                MemoryBar(plan: app.plan, ceilingBytes: settings.memoryCeilingGB * MemoryPlanner.gib).padding(.vertical, 4)
            } header: {
                Text("Memory")
            } footer: {
                note(ceilingNote)
            }

            Section {
                Toggle("Compact long sessions automatically", isOn: $settings.compactionEnabled)
                LabeledContent("Compact at") {
                    HStack {
                        Slider(value: $settings.compactTrigger, in: 0.6...0.95, step: 0.05).frame(width: 220)
                        Text("\(Int(settings.compactTrigger * 100))% of window").monospacedDigit().frame(width: 110, alignment: .trailing)
                    }
                }
                .disabled(!settings.compactionEnabled)
                LabeledContent("Keep word for word") {
                    HStack {
                        Slider(value: $settings.compactKeep, in: 0.1...0.5, step: 0.05).frame(width: 220)
                        Text("newest \(Int(settings.compactKeep * 100))%").monospacedDigit().frame(width: 110, alignment: .trailing)
                    }
                }
                .disabled(!settings.compactionEnabled)
            } header: {
                Text("Auto-compaction")
            } footer: {
                note("The system prompt and newest turns stay word for word; older turns become a summary written by the model. The summary is reused on later requests, so the prefix cache keeps working.")
            }

            Section {
                Toggle("Lean context", isOn: $settings.leanContext)
                Toggle("Ask for economical answers", isOn: $settings.conciseAnswers)
                if app.tokensSaved > 0 {
                    LabeledContent("Saved this session") {
                        Text("about \(app.tokensSaved.formatted()) tokens\(app.outputsPruned > 0 ? " · \(app.outputsPruned) old outputs pruned" : "")")
                            .monospacedDigit().foregroundStyle(Palette.ink2)
                    }
                }
            } header: {
                Text("Token economy")
            } footer: {
                note("Lean context strips terminal colour codes, progress-bar redraws, repeated log lines and minified mega-lines from tool output, and once a session passes half the window it replaces tool output and screenshots older than the newest eight with a one-line note (the model can rerun the tool). It works in blocks, so the prefix cache keeps hitting, and it postpones compaction. Economical answers adds one line to the system prompt: no preamble, recaps or repeated code.")
            }

            Section {
                if app.imageInstalled {
                    Toggle("Let models generate images", isOn: $settings.imageGeneration)
                    if let r = app.lastImage {
                        LabeledContent("Last image") {
                            Text("\(r.width)×\(r.height) · drawn in \(Int(r.seconds)) s · text model paused \(Int(r.pausedSeconds)) s")
                                .monospacedDigit().foregroundStyle(Palette.ink2)
                        }
                    }
                } else {
                    LabeledContent(ImageCatalog.displayName) {
                        HStack {
                            Text(MemoryPlanner.formatGiB(Double(app.imageBytesRemaining))).monospacedDigit().foregroundStyle(Palette.ink2)
                            if case .transfer = app.activity {
                                Button("Pause") { app.cancelImageInstall() }.buttonStyle(SecondaryButtonStyle())
                            } else {
                                Button("Download") { app.installImageModel() }.buttonStyle(PrimaryButtonStyle()).disabled(app.isBusy)
                            }
                        }
                    }
                }
            } header: {
                Text("Image generation")
            } footer: {
                note("When a model calls \(settings.gatewayBase)/v1/images/generations (Asteral Code's generate_image tool does), Asteral pauses \(Catalog.displayName), draws the image with \(ImageCatalog.displayName) through stable-diffusion.cpp (8 steps, about 10 GB in memory), then brings the text model back with its conversation cached, so work continues where it left off. \(ImageCatalog.license)")
            }

            Section {
                Toggle("Quality guidance for every request", isOn: $settings.qualityPrompt)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your instructions").font(Typo.label)
                    TextEditor(text: $settings.customInstructions)
                        .font(Typo.body).scrollContentBackground(.hidden).padding(6).frame(height: 80)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.canvas))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
                }
            } header: {
                Text("System prompt")
            } footer: {
                note("Asteral adds these to the system prompt of every request, from any harness, after the harness's own. Quality guidance (about 90 tokens) asks the model to check facts with its tools instead of guessing, think through edge cases, match the existing style and verify the result against the whole request. Your instructions are for standing preferences, such as a language, tone or house style. The text stays the same from request to request, so the engine's cache keeps working.")
            }

            LearningSection(app: app, settings: settings)

            Section("Effort") {
                Toggle("Apply Asteral's effort to all harnesses", isOn: $settings.enforceEffort)
                Toggle("Cap thinking length (Low 2K, Medium 12K, XHigh 16K tokens for Qwen; Inkling XHigh is never capped)", isOn: $settings.capThinking)
            }

            Section {
                LabeledContent("Gateway port") {
                    TextField("", value: $settings.gatewayPort, format: .number.grouping(.never)).frame(width: 80)
                }
                LabeledContent("Engine port") {
                    TextField("", value: $settings.enginePort, format: .number.grouping(.never)).frame(width: 80)
                }
                Toggle("Allow devices on my network", isOn: $settings.lanAccess)
                LabeledContent("API key") {
                    TextField("", text: $settings.apiKey, prompt: Text("Any key works")).frame(width: 240)
                }
                HStack {
                    if settings.lanAccess && settings.apiKey.isEmpty {
                        Text("Set an API key before sharing on your network.").font(Typo.caption).foregroundStyle(Palette.roseInk)
                    }
                    Spacer()
                    Button("Apply network changes") { app.startGateway() }.buttonStyle(SecondaryButtonStyle())
                }
            } header: {
                Text("Endpoint")
            }

            Section {
                LabeledContent("Folder") {
                    HStack {
                        Text(Paths.root.path).font(Typo.mono).lineLimit(1).truncationMode(.middle)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Paths.models]) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            } header: {
                Text("Storage")
            } footer: {
                note("Everything Asteral stores lives in this folder: models/ for the weights, data/ for settings, engines, logs and the engine's caches. Models \(ModelChoice.allCases.map(\.spec.repo).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")).")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Palette.canvas)
        .tint(Palette.lilacStrong)
        .foregroundStyle(Palette.ink)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
    }

    private var modelExplanation: String {
        let m = settings.modelChoice.spec
        let size = MemoryPlanner.formatGiB(Double(m.target.size))
        let disk = app.modelOnDisk ? "Downloaded." : "\(MemoryPlanner.formatGiB(Double(app.downloadSizeRemaining))) to download when the engine starts."
        let restart = "Switching takes effect when the engine restarts; every model stays on disk."
        let plan = app.plan
        var fit: String
        if plan.fits, plan.streamedLayers > 0 {
            fit = m.streamsDenseFFN
                ? "With \(MemoryPlanner.formatTokens(settings.contextTokens)) of context it fits by running the feed-forward weights of \(plan.streamedLayers) of its \(m.streamLayers) layers on the CPU (slower answers; see the Overview)."
                : "With \(MemoryPlanner.formatTokens(settings.contextTokens)) of context it fits by streaming the experts of \(plan.streamedLayers) of its \(m.streamLayers) layers from the SSD (slower answers; see the Overview)."
        } else if plan.fits {
            fit = "With \(MemoryPlanner.formatTokens(settings.contextTokens)) of context it fits fully in memory"
            if let ub = plan.ubatch, let top = m.llamaUbatchOptions.first, ub < top {
                fit += " by processing prompts \(ub) tokens at a time instead of \(top) (slower prompt processing)"
            }
            fit += "."
        } else {
            fit = "\(MemoryPlanner.formatTokens(settings.contextTokens)) of context doesn't fit in memory under this Mac's GPU limit\(plan.streamedLayers > 0 ? ", even with every expert streamed from the SSD" : ""), so the engine won't start. Lower the context on the Overview page to \(MemoryPlanner.formatTokens(plan.maxContext)) or less\(settings.vision ? ", or turn off Vision input" : "")."
        }
        var engine = "llama.cpp \(m.llamaBuild.version)"
        if let script = m.llamaBuild.buildScript {
            engine = "a local llama.cpp build (\(m.llamaBuild.about))"
            if !EngineController.isInstalled(.llama) { engine += ", which isn't built yet: Asteral builds it (\((script as NSString).lastPathComponent)) the first time you start the engine, in several minutes" }
        }
        if app.engineKind == .splash { engine = "Splash \(SplashEngine.version)" }
        var extra = ""
        if !m.llamaFiles.isEmpty {
            let mapped = m.llamaFiles.reduce(Int64(0)) { $0 + $1.file.size }
            extra += " Its \(m.llamaFiles.map { $0.label.lowercased() }.joined(separator: " and ")) (\(MemoryPlanner.formatGiB(Double(mapped)))) stays on the disk, memory-mapped: llama.cpp reads the few rows each token needs, so it takes no GPU memory or RAM."
        }
        if m.llamaLoop != nil {
            extra += " Looped: layers 12–27 run \(m.loopPasses) times from the same weights (Jason Titus's loop adapter v2.2, MIT), so answers come at roughly 55% of the plain model's speed and the KV cache is about 1.8× larger. Its author found it ties plain Qwen 4 overall, thinks about half as long on planning and bug fixing, and suggests plain Qwen 4 for olympiad math and competition code. Experimental; image input with the loop is untested upstream."
        }
        return "\(m.displayName) (\(size)) runs on \(engine).\(extra) \(fit) \(disk) \(restart)"
    }

    /// The ceiling, and the GPU limit macOS sets: plans use the lower of the two.
    private var splashExplanation: String {
        let where_ = SplashEngine.binary().map { "Installed: \($0.path)." }
            ?? "Not built yet. The first time you start it with this on, Asteral downloads the official Splash \(SplashEngine.version) release (126 MB, checked by SHA-256) and builds its engine with Asteral's kernel for M3 and M4 GPUs, in about a minute. A Splash installed with Homebrew isn't used."
        if [.glimmer, .glimmerIQ2].contains(settings.modelChoice) {
            return "Splash (incoai/splash, Apache-2.0) runs Muse Glimmer 1.5 with its own Metal kernels, about 1.7 times as fast as llama.cpp on the same Mac. The whole model stays in GPU memory with an 8-bit KV cache (6.6 KB per token) and Meta's INT4 DFlash2 draft. It loads a copy of the model whose token embedding is Q8_0, made on this Mac the first time (\(MemoryPlanner.formatGiB(Double(settings.modelChoice.spec.splash?.converted?.size ?? 0)))). With Unsloth's Q4 vision projector, images fit at 132K under the 17.8 GB that macOS gives the GPU of a 24 GB M4 Pro. Where they don't fit, Splash and Auto start for text only, and llama.cpp can read images. " + where_ + " Takes effect when the engine next starts."
        }
        if settings.modelChoice == .inkling {
            return "Splash (incoai/splash, Apache-2.0) runs Inkling 2 Mini with its own Metal kernels: 114 tokens per second on an M5 Pro, against 34 on llama.cpp. It loads the same model file, keeps an 8-bit KV cache (16.9 KB per token) and drafts with DFlash2. The experts that don't fit your memory ceiling stream from the SSD. " + where_ + " Takes effect when the engine next starts."
        }
        return "Splash (incoai/splash, Apache-2.0) runs Qwen4-35B-A3B with its own Metal kernels. It keeps attention and the shared weights in memory, streams the routed experts and the n-gram table from the SSD through what your memory ceiling leaves, stores the KV cache in 4-bit nvfp4 (6.4 KB per token) and drafts with DFlash2. It uses the same model files as llama.cpp. " + where_ + " Takes effect when the engine next starts."
    }

    private var ceilingNote: String {
        let gpu = Double(app.hardware.gpuBudgetBytes)
        var t = "19 GB fits a 24 GB Mac and leaves about 5 GB for macOS. macOS currently lets the GPU use \(MemoryPlanner.formatGiB(gpu))\(app.hardware.wiredLimitMB > 0 ? " (raised)" : "")."
        if gpu < settings.memoryCeilingGB * MemoryPlanner.gib - 0.05 * MemoryPlanner.gib {
            t += " The GPU's share is part of the ceiling, not another one: the model itself gets \(MemoryPlanner.formatGiB(app.budgetBytes)), and the rest holds what runs in ordinary memory. If memory runs out while the engine runs, Asteral stops it."
        }
        return t
    }

    private var engineExplanation: String {
        let m = settings.modelChoice.spec
        var t: String
        if m.splashSupported {
            t = "Engine: Auto uses Splash when it is installed and llama.cpp \(Catalog.llama.version) otherwise; Splash or llama.cpp pins one. Choosing Splash installs it the first time if it isn't there. Switching takes effect when the engine restarts. Now: \(app.engineKind.title)."
        } else {
            t = "\(m.displayName) runs on llama.cpp \(Catalog.llama.version); it can't run on Splash."
        }
        if m.streamLayers > 0, m.streamsDenseFFN {
            t += " Moving layers to the CPU: when the model doesn't fit under the GPU limit, the feed-forward weights of its first layers stay in the model file and the CPU runs them. A dense model reads all of them for every token, so they must fit in RAM too (counted in the plan); nothing is read from the drive while it answers. Asteral measures how many layers have to move, as few as possible. Off: the engine doesn't start until it fits."
        } else if m.streamLayers > 0 {
            t += " Streaming experts: when the model doesn't fit under the GPU limit or your memory ceiling, the experts of its first layers stay in the model file and run on the CPU; macOS keeps what it can in RAM and reads the rest from the drive the models folder is on (keep it on the internal SSD for speed). Asteral measures how many layers have to stream, as few as possible. Off: the engine doesn't start until it fits."
        }
        return t
    }
}


/// Learning: what Asteral picked up from how you work (inspired by Songe's Quick Dream). Every preference shows the
/// words it came from and can be switched off, edited or deleted; the model gets the ones that are on.
private struct LearningSection: View {
    @ObservedObject var app: AppState
    @ObservedObject var settings: AppSettings
    @State private var newText = ""

    var body: some View {
        let _ = app.learningVersion // refresh when the store changes
        let prefs = app.learning.preferences
        Section {
            Toggle("Learn from my conversations", isOn: $settings.learning)
            if settings.learning {
                LabeledContent("Messages kept") {
                    HStack(spacing: 10) {
                        Text("\(app.learning.momentCount) · \(app.learning.newMoments.count) new").monospacedDigit()
                        Button("Forget them") { app.learning.forgetMoments() }.disabled(app.learning.momentCount == 0)
                    }
                }
                LabeledContent("Last dream") {
                    HStack(spacing: 10) {
                        Text(app.dreaming ? "Dreaming…" : app.learning.lastDream.map { $0.formatted(.relative(presentation: .named)) } ?? "Not yet")
                        Button("Dream now") { Task { await app.dream() } }
                            .disabled(app.dreaming || !app.isReady || app.learning.newMoments.isEmpty)
                            .help(app.isReady ? "Look at the new messages now instead of waiting for a quiet moment" : "Start the engine first")
                    }
                }
                if let r = app.learning.lastResult ?? (app.learningStatus.isEmpty ? nil : app.learningStatus) {
                    Text(app.learningStatus.isEmpty ? r : app.learningStatus).font(Typo.caption).foregroundStyle(Palette.ink2)
                }
            }
            if prefs.isEmpty {
                Text(settings.learning ? "Nothing learned yet. Preferences appear here after a dream." : "Learning is off.")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            ForEach(prefs) { p in PreferenceRow(app: app, pref: p) }
            HStack {
                TextField("Add a preference yourself", text: $newText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(newText.trimmingCharacters(in: .whitespaces).count < 4)
            }
        } header: {
            Text("Learning")
        } footer: {
            Text("Like Songe's Quick Dream: Asteral keeps the messages you write (emails, keys and long numbers masked, in data/learning, never sent anywhere). When the engine has been idle for 10 minutes, it asks the model, at low effort, for lasting preferences and corrections, and every request from any harness then gets the ones that are on. A chat with #nolearn, or a request with the header X-Asteral-Learn: off, isn't kept. The note changes only after a dream, so the engine's cache keeps working.")
                .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        let t = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 4 else { return }
        app.learning.update(LearnedPreference(text: t, evidence: "Added by you"))
        newText = ""
    }
}

private struct PreferenceRow: View {
    let app: AppState
    @State var pref: LearnedPreference
    @State private var editing = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { pref.enabled }, set: { pref.enabled = $0; app.learning.update(pref) })).labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                if editing {
                    TextField("Preference", text: $pref.text).textFieldStyle(.roundedBorder)
                        .onSubmit { editing = false; app.learning.update(pref) }
                } else {
                    Text(pref.text).font(Typo.body).foregroundStyle(pref.enabled ? Palette.ink : Palette.ink3)
                }
                if !pref.evidence.isEmpty {
                    Text("From: “\(pref.evidence)”").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(2)
                }
            }
            Spacer()
            Button { if editing { app.learning.update(pref) }; editing.toggle() } label: { Image(systemName: editing ? "checkmark" : "pencil") }
                .buttonStyle(.plain).foregroundStyle(Palette.ink2).help(editing ? "Save" : "Edit")
            Button { app.learning.remove(pref.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Delete")
        }
    }
}
