import AppKit
import AsteralBrand
import SwiftUI

/// A ready-to-install MCP server.
struct MCPEntry: Identifiable {
    enum Kind { case remote(String, oauth: Bool), local(String, [String]) }

    struct Field {
        /// An environment variable, or "header:Name" for a remote server's header.
        let key: String
        let label: String
        let placeholder: String
        var secret = true
        var file = false
        var prefix = ""
    }

    struct Option {
        let label: String
        let args: [String]
    }

    let id: String
    let name: String
    let publisher: String
    let blurb: String
    let monogram: String
    let tint: UInt32
    let kind: Kind
    var fields: [Field] = []
    var option: Option?
    /// What has to be in place for it to work, shown on the card and before installing.
    let needs: String
    let docs: String

    var isRemote: Bool { if case .remote = kind { return true }; return false }
    var usesBrowserSignIn: Bool { if case .remote(_, true) = kind { return true }; return false }
    var how: String {
        switch kind {
        case .remote(_, let oauth): return oauth ? "Remote · sign in with your browser" : (fields.isEmpty ? "Local app" : "Remote · token")
        case .local: return fields.isEmpty ? "Runs on this Mac" : "Runs on this Mac · needs a token"
        }
    }
}

/// The servers offered in Settings → MCP servers. Commands and URLs are the publishers' own (checked November 2026).
enum MCPCatalog {
    static let entries: [MCPEntry] = [
        // Asteral's own server on Figma's free REST API (any plan). Figma's MCP servers need a paid seat (desktop) or
        // an allowlisted client (remote), so they aren't offered.
        MCPEntry(id: "figma", name: "Figma", publisher: "Asteral · Figma REST API", blurb: "Read Figma files on any plan: pages and frames, exact layer specs (sizes, auto layout, colors, type) and rendered frames.",
                 monogram: "F", tint: 0xA259FF, kind: .local(Bundle.main.executablePath ?? "AsteralCode", ["--figma-mcp"]),
                 fields: [.init(key: "FIGMA_TOKEN", label: "Personal access token", placeholder: "figd_…  (leave empty if it's already in Settings → Figma)")],
                 needs: "A Figma personal access token, free on every plan: Figma → Settings → Security → Personal access tokens, with File content set to read. It runs inside Asteral Code; nothing else to install.",
                 docs: "https://help.figma.com/hc/en-us/articles/8085703771159-Manage-personal-access-tokens"),
        MCPEntry(id: "blender", name: "Blender", publisher: "mcp-for-blender (community)", blurb: "Build and edit 3D scenes, objects, materials and renders in a running Blender.",
                 monogram: "B", tint: 0xE87D0D, kind: .local("uvx", ["mcp-for-blender"]),
                 needs: "uv (brew install uv) and the Blender add-on: run `uvx mcp-for-blender setup` once, then keep Blender open.",
                 docs: "https://pypi.org/project/mcp-for-blender/"),
        MCPEntry(id: "canva", name: "Canva", publisher: "Canva (official)", blurb: "Search, create and edit Canva designs, and export them.",
                 monogram: "C", tint: 0x00C4CC, kind: .remote("https://mcp.canva.com/mcp", oauth: true),
                 needs: "A Canva account. You sign in in your browser when it installs.",
                 docs: "https://www.canva.dev/docs/connect/mcp-server/"),
        MCPEntry(id: "notion", name: "Notion", publisher: "Notion (official)", blurb: "Search, read and write pages and databases in your workspace.",
                 monogram: "N", tint: 0x2F2F2F, kind: .remote("https://mcp.notion.com/mcp", oauth: true),
                 needs: "A Notion account. You sign in and pick the pages to share in your browser.",
                 docs: "https://developers.notion.com/docs/mcp"),
        MCPEntry(id: "outlook", name: "Outlook & Microsoft 365", publisher: "Softeria (community)", blurb: "Mail, calendar, contacts, OneDrive and To Do through Microsoft Graph.",
                 monogram: "O", tint: 0x0F6CBD, kind: .local("npx", ["-y", "@softeria/ms-365-mcp-server"]),
                 option: MCPEntry.Option(label: "Work or school account (adds --org-mode)", args: ["--org-mode"]),
                 needs: "A Microsoft account. After installing, ask the agent to run the login tool and enter the code it shows at microsoft.com/devicelogin.",
                 docs: "https://www.npmjs.com/package/@softeria/ms-365-mcp-server"),
        MCPEntry(id: "google-calendar", name: "Google Calendar", publisher: "nspady (community)", blurb: "Events, free/busy and scheduling across your Google calendars.",
                 monogram: "G", tint: 0x1A73E8, kind: .local("npx", ["-y", "@cocal/google-calendar-mcp"]),
                 fields: [MCPEntry.Field(key: "GOOGLE_OAUTH_CREDENTIALS", label: "OAuth credentials file", placeholder: "gcp-oauth.keys.json", secret: false, file: true)],
                 needs: "A Google Cloud OAuth client (Desktop app) with the Calendar API enabled, saved as a JSON file. The first use opens Google sign-in.",
                 docs: "https://www.npmjs.com/package/@cocal/google-calendar-mcp"),
        MCPEntry(id: "slack", name: "Slack", publisher: "korotovsky (community)", blurb: "Read channels and threads, search messages and (optionally) post.",
                 monogram: "S", tint: 0x4A154B, kind: .local("npx", ["-y", "slack-mcp-server@latest", "--transport", "stdio"]),
                 fields: [MCPEntry.Field(key: "SLACK_MCP_XOXP_TOKEN", label: "User OAuth token", placeholder: "xoxp-…")],
                 needs: "A Slack app in your workspace with user-token scopes for the channels you want, installed to get an xoxp- token. Slack's own MCP server only accepts approved apps.",
                 docs: "https://www.npmjs.com/package/slack-mcp-server"),
        MCPEntry(id: "github", name: "GitHub", publisher: "GitHub (official)", blurb: "Issues, pull requests, code search, Actions and repositories.",
                 monogram: "G", tint: 0x24292F, kind: .remote("https://api.githubcopilot.com/mcp/", oauth: false),
                 fields: [MCPEntry.Field(key: "header:Authorization", label: "Personal access token", placeholder: "github_pat_…", prefix: "Bearer ")],
                 needs: "A GitHub personal access token with the repository permissions you want the agent to have.",
                 docs: "https://github.com/github/github-mcp-server"),
        MCPEntry(id: "linear", name: "Linear", publisher: "Linear (official)", blurb: "Find, create and update issues, projects and comments.",
                 monogram: "L", tint: 0x5E6AD2, kind: .remote("https://mcp.linear.app/mcp", oauth: true),
                 needs: "A Linear account. You sign in in your browser when it installs.",
                 docs: "https://linear.app/docs/mcp"),
        MCPEntry(id: "playwright", name: "Playwright", publisher: "Microsoft (official)", blurb: "Drive a real browser: open pages, click, type, fill forms and take snapshots.",
                 monogram: "P", tint: 0x2EAD33, kind: .local("npx", ["-y", "@playwright/mcp@latest"]),
                 needs: "Node.js. The first run downloads a browser into Asteral's folder.",
                 docs: "https://www.npmjs.com/package/@playwright/mcp"),
        MCPEntry(id: "context7", name: "Context7", publisher: "Upstash (official)", blurb: "Current documentation and examples for thousands of libraries.",
                 monogram: "7", tint: 0x0E9F6E, kind: .local("npx", ["-y", "@upstash/context7-mcp"]),
                 needs: "Node.js. Optional API key for higher limits.",
                 docs: "https://www.npmjs.com/package/@upstash/context7-mcp"),
    ]

    static var configFile: URL { CodePaths.data.appendingPathComponent("mcp.json") }

    static func readConfig() -> [String: Any] {
        guard let data = try? Data(contentsOf: configFile), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ["mcpServers": [:]] }
        return j
    }

    /// mcp.json exists but can't be read as JSON (a typo while editing it by hand). Writing would replace the user's
    /// servers and tokens with only the new one, so nothing is written and the user is told.
    @MainActor
    static func configIsBroken() -> Bool {
        guard let data = try? Data(contentsOf: configFile), !data.isEmpty,
              (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) == nil else { return false }
        let alert = NSAlert()
        alert.messageText = "mcp.json has a mistake in it"
        alert.informativeText = "It isn't valid JSON, so nothing was changed, to keep the servers in it. Fix it first (Settings → MCP servers → Edit global servers)."
        alert.runModal()
        return true
    }

    static func writeConfig(_ j: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: configFile, options: .atomic) }
    }

    static func isInstalled(_ e: MCPEntry) -> Bool { ((readConfig()["mcpServers"] as? [String: Any]) ?? [:])[e.id] != nil }

    /// The config entry for Asteral Code's global mcp.json. Local servers get their own HOME inside the Asteral folder,
    /// so the tokens and settings they save stay there too.
    static func config(_ e: MCPEntry, values: [String: String], option: Bool) -> [String: Any] {
        switch e.kind {
        case .remote(let url, _):
            var headers: [String: String] = [:]
            for f in e.fields where f.key.hasPrefix("header:") {
                let v = values[f.key, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { headers[String(f.key.dropFirst(7))] = v.hasPrefix(f.prefix) ? v : f.prefix + v }
            }
            return headers.isEmpty ? ["url": url] : ["url": url, "headers": headers]
        case .local(let command, let args):
            var env = ["HOME": CodePaths.dir(CodePaths.data.appendingPathComponent("mcp-home/\(e.id)", isDirectory: true)).path]
            for f in e.fields where !f.key.hasPrefix("header:") {
                let v = values[f.key, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { env[f.key] = v }
            }
            return ["command": command, "args": args + (option ? e.option?.args ?? [] : []), "env": env]
        }
    }

    @MainActor
    static func install(_ e: MCPEntry, values: [String: String], option: Bool) {
        if configIsBroken() { return }
        var values = values
        if e.id == "figma" {
            // The Figma token goes to data/code/figma-token (owner-only), shared with Settings → Figma, not into mcp.json.
            if let t = values["FIGMA_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { Figma.setToken(t) }
            values["FIGMA_TOKEN"] = nil
        }
        var j = readConfig()
        var servers = j["mcpServers"] as? [String: Any] ?? [:]
        servers[e.id] = config(e, values: values, option: option)
        j["mcpServers"] = servers
        writeConfig(j)
        guard let mcp = MCPManagerHolder.current else { return }
        mcp.reload()
        // Remote servers that sign in through the browser: start sign-in as soon as the server asks for it.
        if e.usesBrowserSignIn {
            Task { @MainActor in
                for _ in 0..<40 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if case .needsSignIn = mcp.servers.first(where: { $0.id == e.id })?.status { mcp.signIn(e.id); return }
                    if mcp.servers.first(where: { $0.id == e.id })?.status == .ready { return }
                }
            }
        }
    }

    @MainActor
    static func remove(_ e: MCPEntry) {
        if configIsBroken() { return }
        var j = readConfig()
        var servers = j["mcpServers"] as? [String: Any] ?? [:]
        if case .remote(let url, _) = e.kind { MCPAuth.signOut(url) }
        servers.removeValue(forKey: e.id)
        j["mcpServers"] = servers
        writeConfig(j)
        MCPManagerHolder.current?.reload()
    }
}

// MARK: Views

struct MCPMarketplace: View {
    @ObservedObject var mcp: MCPManager
    /// Only these servers (by id), in this order; all of them when nil.
    var only: [String]? = nil
    @State private var installing: MCPEntry?
    @State private var version = 0

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(only.map { ids in ids.compactMap { id in MCPCatalog.entries.first { $0.id == id } } } ?? MCPCatalog.entries) { e in card(e) }
        }
        .id(version)
        .sheet(item: $installing) { e in InstallSheet(entry: e) { values, option in
            MCPCatalog.install(e, values: values, option: option)
            version += 1
        } }
    }

    private func card(_ e: MCPEntry) -> some View {
        let installed = MCPCatalog.isInstalled(e)
        let status = mcp.servers.first { $0.id == e.id }?.status
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Monogram(letter: e.monogram, tint: e.tint, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.name).font(Typo.label).foregroundStyle(Palette.ink)
                    Text(e.publisher).font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
                }
                Spacer(minLength: 0)
            }
            Text(e.blurb).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2, reservesSpace: true)
            HStack(spacing: 6) {
                Text(installed ? statusLine(status) : e.how).font(.system(size: 10.5)).foregroundStyle(installed && isProblem(status) ? Palette.roseInk : Palette.ink3).lineLimit(1)
                Spacer(minLength: 4)
                if installed {
                    if case .needsSignIn = status { Button("Sign in") { mcp.signIn(e.id) }.buttonStyle(PrimaryButtonStyle(height: 22)) }
                    Menu {
                        Button("Restart") { mcp.start(e.id) }
                        if e.usesBrowserSignIn, mcp.isSignedIn(e.id) { Button("Sign out") { mcp.signOut(e.id) } }
                        Button("Setup notes") { installing = e }
                        Divider()
                        Button("Remove", role: .destructive) { MCPCatalog.remove(e); version += 1 }
                    } label: { Label("Installed", systemImage: "checkmark").font(Typo.caption.weight(.medium)) }
                        .menuStyle(.button).buttonStyle(SecondaryButtonStyle(height: 22)).fixedSize()
                } else {
                    Button("Install") { installing = e }.buttonStyle(PrimaryButtonStyle(height: 22))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }

    private func isProblem(_ s: MCPManager.Status?) -> Bool { if case .failed = s { return true }; return false }

    private func statusLine(_ s: MCPManager.Status?) -> String {
        switch s {
        case .ready?: return "Connected"
        case .starting?: return "Starting…"
        case .signingIn?: return "Finish signing in in your browser…"
        case .needsSignIn?: return "Needs you to sign in"
        case .needsApproval?: return "Needs your approval (Settings → MCP servers)"
        case .failed(let m)?: return m
        case .disabled?: return "Disabled"
        default: return "Installed"
        }
    }
}

/// A brand-coloured tile with the service's initial (no third-party logos are bundled).
struct Monogram: View {
    let letter: String
    let tint: UInt32
    var size: CGFloat = 32
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Palette.hex(tint))
            Text(letter).font(.system(size: size * 0.46, weight: .bold, design: .rounded)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

private struct InstallSheet: View {
    let entry: MCPEntry
    let install: ([String: String], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var option = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Monogram(letter: entry.monogram, tint: entry.tint, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(Typo.title).foregroundStyle(Palette.ink)
                    Text("\(entry.publisher) · \(entry.how)").font(Typo.caption).foregroundStyle(Palette.ink2)
                }
            }
            Text(entry.blurb).font(Typo.body).foregroundStyle(Palette.ink)
            VStack(alignment: .leading, spacing: 4) {
                Text("Before it works").font(Typo.label).foregroundStyle(Palette.ink)
                Text(entry.needs).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            ForEach(entry.fields, id: \.key) { f in
                VStack(alignment: .leading, spacing: 4) {
                    Text(f.label).font(Typo.label).foregroundStyle(Palette.ink)
                    HStack {
                        if f.secret {
                            SecureField(f.placeholder, text: binding(f.key)).textFieldStyle(.roundedBorder)
                        } else {
                            TextField(f.placeholder, text: binding(f.key)).textFieldStyle(.roundedBorder)
                        }
                        if f.file {
                            Button("Choose…") {
                                let p = NSOpenPanel(); p.allowedContentTypes = [.json]
                                if p.runModal() == .OK, let u = p.url { values[f.key] = u.path }
                            }
                            .buttonStyle(SecondaryButtonStyle(height: 24))
                        }
                    }
                }
            }
            if let o = entry.option { Toggle(o.label, isOn: $option).toggleStyle(.checkbox) }
            Text("Saved in Asteral Code's own MCP settings (data/code/mcp.json)\(entry.isRemote ? "" : "; the server keeps its files in data/code/mcp-home/\(entry.id)"). Tools ask before they run unless they're read-only.")
                .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            HStack {
                Link("Project page", destination: URL(string: entry.docs)!).font(Typo.caption)
                Spacer()
                Button(MCPCatalog.isInstalled(entry) ? "Close" : "Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(height: 28)).keyboardShortcut(.cancelAction)
                if !MCPCatalog.isInstalled(entry) {
                    Button(entry.usesBrowserSignIn ? "Install and sign in" : "Install") { install(values, option); dismiss() }
                        .buttonStyle(PrimaryButtonStyle(height: 28)).keyboardShortcut(.defaultAction)
                        .disabled(entry.fields.contains { !$0.file && values[$0.key, default: ""].trimmingCharacters(in: .whitespaces).isEmpty })
                }
            }
        }
        .padding(22)
        .frame(width: 520)
        .background(Palette.canvas)
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key, default: ""] }, set: { values[key] = $0 })
    }
}
