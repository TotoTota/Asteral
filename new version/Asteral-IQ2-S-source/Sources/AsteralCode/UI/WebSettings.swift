import AsteralBrand
import SwiftUI

/// Settings → Web: which service answers web searches, and what that service gets to see.
struct WebSettings: View {
    @State private var config = WebSearchConfig.load()
    @State private var status: String?
    @State private var checking = false

    var body: some View {
        Form {
            Section {
                Picker("Search service", selection: $config.service) { ForEach(WebSearchConfig.Service.allCases) { Text($0.title).tag($0) } }
                if config.service == .brave {
                    SecureField("Brave Search API key", text: $config.braveKey)
                    Link("Get a key from Brave (needs an account; Brave may charge)", destination: URL(string: "https://api-dashboard.search.brave.com")!)
                }
                if config.service == .searxng { TextField("Server address", text: $config.searxng, prompt: Text("http://localhost:8080")) }
                if config.service != .none {
                    HStack {
                        Button(checking ? "Trying…" : "Try a search") { Task { await tryIt() } }.disabled(!config.ready || checking)
                        if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } header: { Text("Web search") } footer: {
                Text("""
                The words of each search go to the service you pick; your files and chats don't. Every search is shown in the chat. \
                Exa works without an account, with a limit on how many searches are free. Brave needs a key. SearXNG is a search server \
                you run yourself; its settings must allow the json format. The key stays in Asteral's folder, readable only by you, \
                and the agent can't read it.
                """).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("Turn search on or off from + in the message box. In a locked folder, files and commands stay locked and commands stay offline; the web, Nova's browser and your connectors work unless Web is off. Nova opens pages it found by searching or that you gave it, and asks before any other address.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Locked folders") }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onChange(of: config) { _, c in c.save(); status = nil }
    }

    private func tryIt() async {
        checking = true
        defer { checking = false }
        do {
            let r = try await WebSearch.run("today's weather forecast", count: 3, config: config)
            status = r.isEmpty ? "It answered, but found nothing." : "Works: \(r.count) results."
        } catch { status = error.localizedDescription }
    }
}

/// The "Web" part of the + menu in a chat: off, search or full, and the service when none is picked yet.
struct WebMenu: View {
    let level: WebLevel
    var levels: [WebLevel] = WebLevel.current
    let set: (WebLevel) -> Void
    @EnvironmentObject var app: CodeApp

    var body: some View {
        let ready = WebSearchConfig.load().ready
        Menu {
            ForEach(levels) { l in
                Button { set(l) } label: { Label("\(l.title): \(l.blurb)", systemImage: l == level ? "checkmark" : "") }
            }
            if !ready {
                Section("Search needs a service") {
                    Button("Use Exa (no account; search words go to Exa)") { var c = WebSearchConfig.load(); c.service = .exa; c.save(); if level == .off { set(.search) } }
                    Button("Brave or my own server…") { CodeSettingsSheet.initialTab = "Web"; app.showSettings = true }
                }
            }
        } label: { Label("Web: " + (level == .search && !ready ? "Set up search" : level.title), systemImage: "globe") }
    }
}
