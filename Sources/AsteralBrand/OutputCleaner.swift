import Foundation

/// Shortens command and tool output without losing meaning: terminal colour codes, progress-bar redraws, long runs
/// of identical lines and minified mega-lines go. Deterministic, so the same output always cleans the same way.
public enum OutputCleaner {
    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}]*\u{07}")

    public static func clean(_ text: String) -> String {
        var s = text
        if s.contains("\u{1B}") {
            s = ansi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        guard s.contains("\r") || s.count > 2000 || s.contains("\n") else { return s }
        var out: [Substring] = []
        var lines = s.split(separator: "\n", omittingEmptySubsequences: false)
        // Progress bars redraw with carriage returns; only the last state matters.
        for i in lines.indices where lines[i].contains("\r") {
            let parts = lines[i].split(separator: "\r", omittingEmptySubsequences: true)
            lines[i] = parts.last ?? ""
        }
        var i = 0
        while i < lines.count {
            var line = lines[i]
            if line.count > 2000 {
                line = Substring(String(line.prefix(1600)) + " … [\(line.count - 1600) more characters on this line]")
            }
            // Eight or more identical non-blank lines in a row (logs, retries) collapse to one.
            var j = i + 1
            while j < lines.count && lines[j] == lines[i] { j += 1 }
            let run = j - i
            if run >= 8 && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                out.append(line)
                out.append(Substring("… (the line above repeats \(run - 1) more times)"))
                i = j
                continue
            }
            out.append(line)
            i += 1
        }
        return out.joined(separator: "\n")
    }

}
