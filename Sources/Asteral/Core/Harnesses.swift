import AsteralBrand
import AppKit
import Foundation

/// Coding agents and apps that can run on Asteral, launched pre-wired (like `ollama launch`) or set up by copy-paste.
struct Harness: Identifiable {
    /// launch: Terminal opens it pre-wired. snippet: copy-paste setup. app: an app that opens directly.
    /// unsupported: listed so people know why it can't connect.
    enum Mode { case launch, snippet, app, unsupported }

    let id: String
    let name: String
    let tagline: String
    let symbol: String
    let binary: String?
    let install: String
    let mode: Mode
    let speaks: String
    /// App bundles whose icon represents it when installed (looked up in /Applications and ~/Applications).
    var apps: [String] = []
    var monogram: String = ""
    var tint: UInt32 = 0xB9A7E8
    var docs: String? = nil
    var group: String = "Coding agents"
}

struct HarnessContext {
    let base: String // http://127.0.0.1:7777
    let key: String
    let context: Int
    let model = Catalog.servedName

    var v1: String { base + "/v1" }
}

enum Harnesses {
    static let all: [Harness] = [
        Harness(id: "asteral-code", name: "Asteral Code", tagline: "Asteral's own coding and design app",
                symbol: "sparkles", binary: nil, install: "", mode: .app, speaks: "OpenAI Chat",
                apps: ["Asteral Code.app"], monogram: "✦", tint: 0xA88FE6),
        Harness(id: "claude", name: "Claude Code", tagline: "Anthropic's agentic coding in your terminal",
                symbol: "chevron.left.forwardslash.chevron.right", binary: "claude",
                install: "npm install -g @anthropic-ai/claude-code", mode: .launch, speaks: "Anthropic Messages",
                apps: ["Claude.app"], monogram: "C", tint: 0xD97757, docs: "https://docs.claude.com/en/docs/claude-code"),
        Harness(id: "codex", name: "Codex CLI", tagline: "OpenAI's terminal coding agent",
                symbol: "terminal", binary: "codex", install: "npm install -g @openai/codex", mode: .launch,
                speaks: "OpenAI Responses", apps: ["Codex.app"], monogram: "X", tint: 0x1F1F1F, docs: "https://github.com/openai/codex"),
        Harness(id: "opencode", name: "OpenCode", tagline: "Open-source agent with plan/build modes",
                symbol: "square.stack.3d.up", binary: "opencode", install: "npm install -g opencode-ai", mode: .launch,
                speaks: "OpenAI Chat", apps: ["OpenCode.app"], monogram: "O", tint: 0x2B2B2B, docs: "https://opencode.ai"),
        Harness(id: "codewhale", name: "CodeWhale (DeepSeek TUI)", tagline: "Community terminal agent built for DeepSeek, any provider",
                symbol: "fish", binary: "codewhale", install: "npm install -g codewhale", mode: .launch, speaks: "OpenAI Chat",
                monogram: "D", tint: 0x4D6BFE, docs: "https://github.com/codewhale-hq/CodeWhale"),
        Harness(id: "aider", name: "Aider", tagline: "Pair programming with git-aware edits",
                symbol: "person.2.wave.2", binary: "aider", install: "python3 -m pip install aider-install && aider-install",
                mode: .launch, speaks: "OpenAI Chat", monogram: "A", tint: 0x14B014, docs: "https://aider.chat"),
        Harness(id: "openclaw", name: "OpenClaw", tagline: "Personal agent that works across your apps and chats",
                symbol: "pawprint", binary: "openclaw", install: "npm install -g openclaw@latest", mode: .snippet, speaks: "OpenAI Chat",
                apps: ["OpenClaw.app"], monogram: "OC", tint: 0xE5484D, docs: "https://docs.openclaw.ai/gateway/config-tools/custom-providers"),
        Harness(id: "hermes", name: "Hermes Agent", tagline: "Nous Research's self-improving agent for the terminal",
                symbol: "h.circle", binary: "hermes", install: "curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash",
                mode: .snippet, speaks: "OpenAI Chat", monogram: "H", tint: 0x6B4FC8, docs: "https://hermes-agent.nousresearch.com/docs/getting-started/quickstart"),
        Harness(id: "hermes-desktop", name: "Hermes Desktop", tagline: "Desktop app for Hermes Agent",
                symbol: "macwindow", binary: nil, install: "", mode: .snippet, speaks: "OpenAI Chat",
                apps: ["Hermes.app", "Hermes Desktop.app", "Hermes Agent.app"], monogram: "H", tint: 0x8B6FE0, group: "Editors and apps"),
        Harness(id: "cline", name: "Cline", tagline: "Autonomous coding agent in VS Code",
                symbol: "chevron.left.forwardslash.chevron.right", binary: nil, install: "", mode: .snippet, speaks: "OpenAI Chat",
                monogram: "C", tint: 0x2F2F2F, docs: "https://docs.cline.bot/provider-config/openai-compatible", group: "Editors and apps"),
        Harness(id: "continue", name: "Continue", tagline: "VS Code & JetBrains assistant",
                symbol: "puzzlepiece.extension", binary: nil, install: "", mode: .snippet, speaks: "OpenAI Chat",
                monogram: "C", tint: 0x1E1E2E, group: "Editors and apps"),
        Harness(id: "zed", name: "Zed", tagline: "Agent panel in the Zed editor",
                symbol: "bolt.horizontal", binary: nil, install: "", mode: .snippet, speaks: "OpenAI Chat",
                apps: ["Zed.app"], monogram: "Z", tint: 0x084CCF, group: "Editors and apps"),
        Harness(id: "openwebui", name: "Open WebUI & chat apps", tagline: "Any app with an OpenAI-compatible setting",
                symbol: "bubble.left.and.text.bubble.right", binary: nil, install: "", mode: .snippet, speaks: "OpenAI Chat",
                monogram: "W", tint: 0x3A3A3A, group: "Editors and apps"),
        Harness(id: "chatgpt", name: "ChatGPT", tagline: "OpenAI's app connects only to OpenAI's servers",
                symbol: "bubble.left", binary: nil, install: "", mode: .unsupported, speaks: "—",
                apps: ["ChatGPT.app"], monogram: "G", tint: 0x10A37F, group: "Editors and apps"),
        Harness(id: "sdk", name: "SDKs & curl", tagline: "OpenAI and Anthropic client libraries",
                symbol: "curlybraces", binary: nil, install: "", mode: .snippet, speaks: "Both",
                monogram: "{}", tint: 0x5A5470, group: "Editors and apps"),
    ]

    /// The installed app that represents a harness, for its icon.
    static func appURL(_ h: Harness) -> URL? {
        if h.id == "asteral-code" {
            for local in [Paths.root.appendingPathComponent("dist/Asteral Code.app"), Paths.root.appendingPathComponent("Asteral Code.app")]
            where FileManager.default.fileExists(atPath: local.path) { return local }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "app.asteral.AsteralCode")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for dir in ["/Applications", home + "/Applications"] {
            for name in h.apps where FileManager.default.fileExists(atPath: "\(dir)/\(name)") { return URL(fileURLWithPath: "\(dir)/\(name)") }
        }
        return nil
    }

    // MARK: Detection

    static func locate(_ binary: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let common = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                      "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/.cargo/bin"]
        for dir in common where FileManager.default.isExecutableFile(atPath: "\(dir)/\(binary)") {
            return "\(dir)/\(binary)"
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lic", "command -v \(binary)"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(6)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { p.terminate(); return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return p.terminationStatus == 0 && text.hasPrefix("/") ? text : nil
    }

    // MARK: Launch scripts

    static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func script(for h: Harness, ctx: HarnessContext, folder: String, path: String? = nil) -> String? {
        let exe = q(path ?? h.binary ?? h.id)
        var lines = [
            "#!/bin/zsh -l",
            "cd \(q(folder)) || exit 1",
            "clear",
            "printf '\\n  \\033[38;5;222m✦ Asteral\\033[0m → \(h.name)  ·  \(Catalog.displayName) \(Catalog.variant)  ·  \(MemoryPlanner.formatTokens(ctx.context)) context\\n\\n'",
            "if ! curl -sf \(q(ctx.base + "/health")) >/dev/null; then echo '  Asteral is not running. Open Asteral and press Ignite first.'; exit 1; fi",
        ]
        switch h.id {
        case "claude":
            lines += [
                "unset ANTHROPIC_API_KEY",
                "export ANTHROPIC_BASE_URL=\(q(ctx.base))",
                "export ANTHROPIC_AUTH_TOKEN=\(q(ctx.key))",
                "export ANTHROPIC_MODEL=\(ctx.model) ANTHROPIC_SMALL_FAST_MODEL=\(ctx.model)",
                "export ANTHROPIC_DEFAULT_OPUS_MODEL=\(ctx.model) ANTHROPIC_DEFAULT_SONNET_MODEL=\(ctx.model) ANTHROPIC_DEFAULT_HAIKU_MODEL=\(ctx.model)",
                "export CLAUDE_CODE_MAX_CONTEXT_TOKENS=\(ctx.context) CLAUDE_CODE_AUTO_COMPACT_WINDOW=\(ctx.context)",
                "export CLAUDE_CODE_USE_BEDROCK=0 CLAUDE_CODE_USE_VERTEX=0 CLAUDE_CODE_USE_FOUNDRY=0",
                "export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1",
                "exec \(exe) --model \(ctx.model)",
            ]
        case "codex":
            let provider = "{name=\"Asteral\",base_url=\"\(ctx.v1)\",env_key=\"ASTERAL_API_KEY\",wire_api=\"responses\"}"
            lines += [
                "export ASTERAL_API_KEY=\(q(ctx.key))",
                "exec \(exe) -c \(q("model=\"\(ctx.model)\"")) -c \(q("model_provider=\"asteral\""))"
                    + " -c \(q("model_providers.asteral=\(provider)"))"
                    + " -c model_context_window=\(ctx.context) -c model_auto_compact_token_limit=\(ctx.context * 9 / 10)"
                    + " -c \(q("web_search=\"disabled\""))",
            ]
        case "opencode":
            let output = min(32_768, ctx.context / 4)
            let efforts = Dictionary(uniqueKeysWithValues: Effort.allCases.map { ($0.rawValue, ["reasoningEffort": $0.rawValue]) })
            let served = "asteral/\(ctx.model)"
            let config: [String: Any] = [
                "model": served, "small_model": served,
                "provider": ["asteral": [
                    "npm": "@ai-sdk/openai-compatible", "name": "Asteral",
                    "options": ["baseURL": ctx.v1, "apiKey": ctx.key],
                    "models": [ctx.model: [
                        "name": "\(Catalog.displayName) (Asteral)", "reasoning": true, "variants": efforts,
                        "limit": ["context": ctx.context, "input": ctx.context - output, "output": output],
                    ]],
                ]],
            ]
            let json = String(decoding: (try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
            lines += [
                "export OPENCODE_CONFIG_CONTENT=\(q(json))",
                "major=$(\(exe) --version 2>/dev/null | sed -E 's/^[^0-9]*([0-9]+).*/\\1/')",
                "if [ \"${major:-0}\" -ge 2 ] 2>/dev/null; then exec \(exe) --standalone; else exec \(exe); fi",
            ]
        case "aider":
            lines += [
                "export OPENAI_API_BASE=\(q(ctx.v1)) OPENAI_API_KEY=\(q(ctx.key))",
                "exec \(exe) --model openai/\(ctx.model) --no-show-model-warnings",
            ]
        case "codewhale":
            // CodeWhale's generic OpenAI-compatible route, from environment variables only (no config file written).
            lines += [
                "export OPENAI_BASE_URL=\(q(ctx.v1)) OPENAI_API_KEY=\(q(ctx.key)) OPENAI_MODEL=\(ctx.model)",
                "exec \(exe) --provider openai --model \(ctx.model)",
            ]
        default:
            return nil
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func launch(_ h: Harness, ctx: HarnessContext, folder: String, path: String?) throws {
        guard let text = script(for: h, ctx: ctx, folder: folder, path: path) else { return }
        let url = Paths.launchers.appendingPathComponent("\(h.id).command")
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", "Terminal", url.path]
        try open.run()
    }

    // MARK: Snippets

    static func snippet(for h: Harness, ctx: HarnessContext) -> String {
        switch h.id {
        case "claude":
            return """
            ANTHROPIC_BASE_URL=\(ctx.base) ANTHROPIC_AUTH_TOKEN=\(ctx.key) \\
            ANTHROPIC_MODEL=\(ctx.model) ANTHROPIC_SMALL_FAST_MODEL=\(ctx.model) \\
            CLAUDE_CODE_AUTO_COMPACT_WINDOW=\(ctx.context) claude --model \(ctx.model)
            """
        case "codex":
            return """
            # ~/.codex/config.toml
            [model_providers.asteral]
            name = "Asteral"
            base_url = "\(ctx.v1)"
            env_key = "ASTERAL_API_KEY"
            wire_api = "responses"

            [profiles.asteral]
            model = "\(ctx.model)"
            model_provider = "asteral"
            model_context_window = \(ctx.context)
            model_auto_compact_token_limit = \(ctx.context * 9 / 10)

            # then: ASTERAL_API_KEY=\(ctx.key) codex --profile asteral
            """
        case "opencode":
            return """
            // opencode.json
            {
              "provider": {
                "asteral": {
                  "npm": "@ai-sdk/openai-compatible",
                  "name": "Asteral",
                  "options": { "baseURL": "\(ctx.v1)", "apiKey": "\(ctx.key)" },
                  "models": { "\(ctx.model)": { "reasoning": true, "limit": { "context": \(ctx.context), "output": 32768 } } }
                }
              },
              "model": "asteral/\(ctx.model)"
            }
            """
        case "aider":
            return "OPENAI_API_BASE=\(ctx.v1) OPENAI_API_KEY=\(ctx.key) aider --model openai/\(ctx.model)"
        case "codewhale":
            return """
            # Terminal (nothing written to CodeWhale's config):
            OPENAI_BASE_URL=\(ctx.v1) OPENAI_API_KEY=\(ctx.key) OPENAI_MODEL=\(ctx.model) \\
              codewhale --provider openai --model \(ctx.model)

            # Or permanently, in ~/.codewhale/config.toml:
            provider = "asteral"

            [providers.asteral]
            kind = "openai-compatible"
            base_url = "\(ctx.v1)"
            model = "\(ctx.model)"
            context_window = \(ctx.context)
            """
        case "openclaw":
            return """
            // Add to your OpenClaw config (models.providers), then pick the model asteral/\(ctx.model):
            {
              "models": {
                "providers": {
                  "asteral": {
                    "baseUrl": "\(ctx.v1)",
                    "apiKey": "\(ctx.key)",
                    "api": "openai-completions",
                    "models": [
                      { "id": "\(ctx.model)", "name": "\(Catalog.displayName) (Asteral)",
                        "contextWindow": \(ctx.context), "maxTokens": 32768 }
                    ]
                  }
                }
              }
            }
            // If you restrict models with agents.defaults.modelPolicy.allow, add "asteral/\(ctx.model)" there.
            """
        case "hermes":
            return """
            # In Terminal, run:  hermes model
            # choose "Custom endpoint (enter URL manually)" and answer:
              API base URL:    \(ctx.v1)
              API key:         \(ctx.key)
              Model:           \(ctx.model)
              Context length:  \(ctx.context)

            # Or set the endpoint in ~/.hermes/.env:
            OPENAI_BASE_URL=\(ctx.v1)
            OPENAI_API_KEY=\(ctx.key)
            """
        case "hermes-desktop":
            return """
            Hermes Desktop → Settings → Providers → Custom Endpoints → Add
              Base URL:        \(ctx.v1)
              API key:         \(ctx.key)
              Model:           \(ctx.model)
              Context length:  \(ctx.context)

            Hermes Desktop and the Hermes CLI share one config, so setting it in either works for both.
            """
        case "cline":
            return """
            VS Code → Cline → Settings (gear) → API Provider: OpenAI Compatible
              Base URL:        \(ctx.v1)
              API Key:         \(ctx.key)
              Model ID:        \(ctx.model)
              Context window:  \(ctx.context)
              Supports images: on only if Vision input is on in Asteral
            """
        case "chatgpt":
            return """
            The ChatGPT app can only talk to OpenAI's own servers: it has no setting for a custom or local model,
            so it can't use Asteral.

            For a ChatGPT-style chat with your local model, use Asteral's own Chat page, Open WebUI, or any chat
            app with an "OpenAI-compatible" connection:
              Base URL:  \(ctx.v1)
              API key:   \(ctx.key)
              Model:     \(ctx.model)

            For OpenAI's coding agent, use Codex CLI above: it connects to Asteral.
            """
        case "continue":
            return """
            # ~/.continue/config.yaml
            models:
              - name: Asteral · \(Catalog.displayName)
                provider: openai
                model: \(ctx.model)
                apiBase: \(ctx.v1)
                apiKey: \(ctx.key)
                defaultCompletionOptions:
                  contextLength: \(ctx.context)
                roles: [chat, edit, apply]
            """
        case "zed":
            return """
            // Zed settings.json
            "language_models": {
              "openai_compatible": {
                "Asteral": {
                  "api_url": "\(ctx.v1)",
                  "available_models": [
                    { "name": "\(ctx.model)", "display_name": "\(Catalog.displayName) (Asteral)",
                      "max_tokens": \(ctx.context), "capabilities": { "tools": true } }
                  ]
                }
              }
            }
            // API key when Zed asks: \(ctx.key)
            """
        case "openwebui":
            return """
            OpenAI-compatible connection
              Base URL:  \(ctx.v1)
              API key:   \(ctx.key)
              Model:     \(ctx.model)

            Anthropic-compatible connection
              Base URL:  \(ctx.base)
            """
        default:
            return """
            # OpenAI
            curl \(ctx.v1)/chat/completions -H 'Authorization: Bearer \(ctx.key)' \\
              -H 'Content-Type: application/json' \\
              -d '{"model":"\(ctx.model)","messages":[{"role":"user","content":"Hello"}],"stream":true}'

            # Anthropic
            curl \(ctx.base)/v1/messages -H 'x-api-key: \(ctx.key)' -H 'anthropic-version: 2023-06-01' \\
              -H 'Content-Type: application/json' \\
              -d '{"model":"\(ctx.model)","max_tokens":1024,"messages":[{"role":"user","content":"Hello"}]}'

            # Python
            from openai import OpenAI
            client = OpenAI(base_url="\(ctx.v1)", api_key="\(ctx.key)")
            """
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
