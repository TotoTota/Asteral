import Foundation

/// The benchmark's report: one self-contained HTML page (screenshots copied next to it).
enum BenchReport {
    static func html(_ r: Bench.Report, reportDir: URL) -> String {
        func e(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func dur(_ s: Double) -> String { s < 90 ? "\(Int(s.rounded())) s" : String(format: "%.1f min", s / 60) }
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        let efforts = r.runs.map(\.effort).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let taskIDs = r.runs.map(\.task).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

        // Screenshots live next to the report so it can be opened and moved as a folder.
        let shotsDir = reportDir.appendingPathComponent("shots", isDirectory: true)
        var shotPaths: [String: [String]] = [:]
        for run in r.runs where !run.screenshots.isEmpty {
            try? FileManager.default.createDirectory(at: shotsDir, withIntermediateDirectories: true)
            shotPaths[run.task + run.effort + "\(run.attempt)"] = run.screenshots.map { src in
                let name = "\(run.task)-\(run.effort)-\(run.attempt)-\(URL(fileURLWithPath: src).lastPathComponent)"
                try? FileManager.default.removeItem(at: shotsDir.appendingPathComponent(name))
                try? FileManager.default.copyItem(atPath: src, toPath: shotsDir.appendingPathComponent(name).path)
                return "shots/" + name
            }
        }

        var body = ""
        let title = r.validate ? "Benchmark self-check" : "Asteral benchmark"
        body += "<header><div><p class=\"eyebrow\">\(e(df.string(from: r.started)))\(r.label.isEmpty ? "" : " · " + e(r.label))</p><h1>\(title)</h1>"
        if r.validate {
            body += "<p class=\"lede\">No model involved: each task's checks must fail on the starting project and pass on the reference solution.</p>"
        } else {
            body += "<p class=\"lede\">\(e(r.engine["model"] ?? "Local model")) through Asteral Code's agent, on \(e(r.machine["chip"] ?? "this Mac")) with \(e(r.machine["memory"] ?? "")).</p>"
        }
        body += "</div></header>"

        // Headline cards: pass rate and time per effort.
        if !r.runs.isEmpty {
            body += "<section class=\"cards\">"
            for eff in efforts {
                let rs = r.runs.filter { $0.effort == eff }
                let passed = rs.filter(\.passed).count
                let time = rs.reduce(0) { $0 + $1.seconds }
                body += "<div class=\"card\"><p class=\"label\">\(e(eff.capitalized))</p><p class=\"big\">\(passed)<span>/\(rs.count)</span></p><p class=\"sub\">\(r.validate ? "tasks behave correctly" : "tasks passed")</p>"
                if !r.validate {
                    let tokens = rs.reduce(0) { $0 + $1.completionTokens }
                    body += "<p class=\"meta\">\(dur(time)) in total · median \(dur(median(rs.map(\.seconds)))) per task · \(tokens.formatted()) tokens written</p>"
                }
                body += "</div>"
            }
            body += "</section>"
        }

        // Speed.
        if !r.speed.isEmpty {
            body += "<section><h2>Speed</h2><p class=\"note\">One request per prompt size, made of real source code, at low effort. Reading in is how fast the prompt is processed before the first word appears; writing is how fast the answer streams after that.</p>"
            body += "<table><thead><tr><th>Prompt</th><th class=\"n\">Wait for first token</th><th class=\"n\">Reading in</th><th class=\"n\">Writing</th></tr></thead><tbody>"
            for s in r.speed {
                if let err = s.error { body += "<tr><td>\(s.targetTokens.formatted()) tokens</td><td colspan=\"3\" class=\"bad\">\(e(err))</td></tr>"; continue }
                body += "<tr><td>\(s.promptTokens.formatted()) tokens</td><td class=\"n\">\(String(format: "%.1f s", s.timeToFirstToken))</td><td class=\"n\">\(Int(s.prefillPerSecond).formatted()) tok/s</td><td class=\"n\">\(String(format: "%.1f", s.decodePerSecond)) tok/s</td></tr>"
            }
            body += "</tbody></table></section>"
        }

        // Task matrix.
        if !r.runs.isEmpty {
            body += "<section><h2>Tasks</h2><table class=\"matrix\"><thead><tr><th>Task</th>"
            for eff in efforts { body += "<th>\(e(eff.capitalized))</th>" }
            body += "</tr></thead><tbody>"
            for id in taskIDs {
                guard let any = r.runs.first(where: { $0.task == id }) else { continue }
                body += "<tr><td><b>\(e(any.title))</b><br><span class=\"muted\">\(e(any.category)) · \(e(any.language))</span></td>"
                for eff in efforts {
                    let rs = r.runs.filter { $0.task == id && $0.effort == eff }
                    body += "<td>" + rs.map { run in
                        var cell = "<a href=\"#\(e(run.task))-\(e(run.effort))-\(run.attempt)\" class=\"pill \(run.passed ? "ok" : "no")\">\(run.passed ? "Pass" : "Fail") · \(run.score)</a>"
                        if !r.validate { cell += "<span class=\"muted small\">\(dur(run.seconds)) · \(run.completionTokens.formatted()) tok\(run.timedOut ? " · timed out" : "")</span>" }
                        return cell
                    }.joined(separator: "<br>") + "</td>"
                }
                body += "</tr>"
            }
            body += "</tbody></table></section>"
        }

        // Details per run.
        if !r.runs.isEmpty {
            body += "<section><h2>Runs</h2>"
            for run in r.runs {
                body += "<details id=\"\(e(run.task))-\(e(run.effort))-\(run.attempt)\"><summary><span class=\"pill \(run.passed ? "ok" : "no")\">\(run.passed ? "Pass" : "Fail")</span> <b>\(e(run.title))</b> · \(e(run.effort.capitalized))\(run.attempt > 1 ? " · run \(run.attempt)" : "")</summary><div class=\"run\">"
                if !r.validate {
                    var facts = ["\(dur(run.seconds))", "\(run.requests) model requests", "\(run.completionTokens.formatted()) tokens written",
                                 "largest prompt \(run.peakPromptTokens.formatted()) tokens", "\(run.toolCalls) tool calls\(run.failedToolCalls > 0 ? " (\(run.failedToolCalls) failed)" : "")"]
                    if run.fixRounds > 0 { facts.append("\(run.fixRounds) automatic fix round\(run.fixRounds == 1 ? "" : "s")") }
                    if run.compactions > 0 { facts.append("\(run.compactions) compaction\(run.compactions == 1 ? "" : "s")") }
                    if run.permissionsDenied > 0 { facts.append("\(run.permissionsDenied) command\(run.permissionsDenied == 1 ? "" : "s") blocked") }
                    if run.timedOut { facts.append("timed out") }
                    body += "<p class=\"facts\">\(facts.map(e).joined(separator: " · "))</p>"
                    if let f = run.failure { body += "<p class=\"bad\">\(e(f))</p>" }
                }
                body += "<h3>Checks</h3><ul class=\"checks\">"
                for c in run.checks {
                    body += "<li class=\"\(c.passed ? "ok" : "no")\"><span class=\"mark\">\(c.passed ? "✓" : "✗")</span> \(e(c.name))\(c.required ? "" : " <span class=\"muted\">(bonus)</span>")"
                    if !c.passed && !c.detail.isEmpty { body += "<pre>\(e(String(c.detail.suffix(1200))))</pre>" }
                    body += "</li>"
                }
                body += "</ul>"
                if let shots = shotPaths[run.task + run.effort + "\(run.attempt)"] {
                    body += "<h3>Screens</h3><div class=\"shots\">" + shots.map { "<a href=\"\(e($0))\"><img src=\"\(e($0))\" alt=\"\"></a>" }.joined() + "</div>"
                }
                if !run.filesChanged.isEmpty { body += "<h3>Files changed</h3><p class=\"mono\">\(run.filesChanged.map(e).joined(separator: "<br>"))</p>" }
                if !run.answer.isEmpty { body += "<h3>Final answer</h3><blockquote>\(e(run.answer).replacingOccurrences(of: "\n", with: "<br>"))</blockquote>" }
                if !run.tools.isEmpty { body += "<h3>Steps</h3><ol class=\"steps\">\(run.tools.map { "<li>\(e($0))</li>" }.joined())</ol>" }
                body += "<p class=\"muted small mono\">\(e(run.folder))</p></div></details>"
            }
            body += "</section>"
        }

        // Settings.
        var context = r.machine.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        context += r.engine.sorted { $0.key < $1.key }.map { ("engine " + $0.key, $0.value) }
        context += r.settings.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        if !context.isEmpty {
            body += "<section><h2>Setup</h2><table class=\"kv\"><tbody>" + context.map { "<tr><td>\(e($0.0))</td><td class=\"mono\">\(e($0.1))</td></tr>" }.joined() + "</tbody></table>"
            body += "<p class=\"note\">Pass means every required check passed; bonus checks only add to the score. Checks are hidden from the agent. Commands that install packages or use the network are blocked, and the agent runs in Accept edits mode with every other permission granted.</p></section>"
        }

        return """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(title)</title>
        <style>
        :root { --bg: #FBFAF7; --surface: #FFFFFF; --line: #E9E3D6; --ink: #3A2F5E; --ink2: #736C86; --lilac: #D6C8F4; --aqua: #B9E4E8; --aquaInk: #1B4A50; --rose: #F4C6CF; --roseInk: #6B2737; --butter: #F7E7AE; }
        @media (prefers-color-scheme: dark) { :root { --bg: #17151C; --surface: #24212D; --line: rgba(255,255,255,.09); --ink: #EFEAFB; --ink2: #ADA6C2; } }
        * { box-sizing: border-box; }
        body { margin: 0; background: var(--bg); color: var(--ink); font: 15px/1.5 -apple-system, system-ui, sans-serif; }
        main { max-width: 1060px; margin: 0 auto; padding: 40px 24px 80px; }
        header { margin-bottom: 28px; }
        h1 { font: 650 34px/1.15 ui-rounded, -apple-system, system-ui, sans-serif; margin: 4px 0 8px; }
        h2 { font: 650 20px ui-rounded, -apple-system, system-ui, sans-serif; margin: 40px 0 12px; }
        h3 { font-size: 13px; text-transform: uppercase; letter-spacing: .06em; color: var(--ink2); margin: 18px 0 6px; }
        .eyebrow, .muted { color: var(--ink2); } .eyebrow { margin: 0; font-size: 13px; } .lede { color: var(--ink2); margin: 0; max-width: 720px; }
        .small { font-size: 12px; display: block; } .mono, pre { font: 12px/1.5 ui-monospace, Menlo, monospace; }
        .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 14px; }
        .card { background: var(--surface); border: 1px solid var(--line); border-radius: 14px; padding: 18px 20px; }
        .card .label { margin: 0; font-weight: 600; } .card .big { font: 650 44px/1 ui-rounded, -apple-system, sans-serif; margin: 10px 0 2px; }
        .card .big span { font-size: 22px; color: var(--ink2); } .card .sub { margin: 0; color: var(--ink2); } .card .meta { margin: 10px 0 0; font-size: 13px; color: var(--ink2); }
        table { width: 100%; border-collapse: collapse; background: var(--surface); border: 1px solid var(--line); border-radius: 12px; overflow: hidden; }
        th, td { text-align: left; padding: 10px 14px; border-bottom: 1px solid var(--line); vertical-align: top; } th { font-size: 13px; color: var(--ink2); font-weight: 600; }
        tr:last-child td { border-bottom: none; } td.n, th.n { text-align: right; font-variant-numeric: tabular-nums; }
        .pill { display: inline-block; padding: 2px 10px; border-radius: 999px; font-size: 13px; font-weight: 600; text-decoration: none; }
        .pill.ok { background: var(--aqua); color: var(--aquaInk); } .pill.no { background: var(--rose); color: var(--roseInk); }
        .bad { color: var(--roseInk); } @media (prefers-color-scheme: dark) { .bad { color: var(--rose); } }
        details { background: var(--surface); border: 1px solid var(--line); border-radius: 12px; margin: 10px 0; }
        summary { cursor: pointer; padding: 12px 16px; list-style: none; } summary::-webkit-details-marker { display: none; }
        .run { padding: 0 18px 16px; } .facts { color: var(--ink2); margin: 0; }
        .checks { list-style: none; padding: 0; margin: 0; } .checks li { padding: 3px 0; } .checks .mark { display: inline-block; width: 18px; font-weight: 700; }
        .checks li.ok .mark { color: #2E8B87; } .checks li.no .mark { color: #C2546B; }
        pre { background: var(--bg); border: 1px solid var(--line); border-radius: 8px; padding: 10px; overflow-x: auto; white-space: pre-wrap; margin: 6px 0 8px 18px; }
        blockquote { margin: 0; padding: 10px 14px; border-left: 3px solid var(--lilac); background: var(--bg); border-radius: 0 8px 8px 0; }
        .steps { margin: 0; padding-left: 22px; font-size: 13px; color: var(--ink2); max-height: 240px; overflow-y: auto; }
        .shots { display: grid; grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); gap: 10px; } .shots img { width: 100%; border-radius: 8px; border: 1px solid var(--line); display: block; }
        .note { color: var(--ink2); font-size: 13px; max-width: 760px; } .kv td:first-child { color: var(--ink2); width: 40%; }
        @media (max-width: 640px) { main { padding: 24px 16px 60px; } th, td { padding: 8px 10px; } .matrix { font-size: 13px; } }
        </style></head>
        <body><main>
        \(body)
        </main></body></html>
        """
    }

    static func median(_ xs: [Double]) -> Double {
        let s = xs.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
