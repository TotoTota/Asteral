import CryptoKit
import Foundation

/// Notices a runaway agent without capping its output: the same tool call over and over, or a long stretch of
/// calls that neither try anything new nor change anything. It never stops the agent itself; the session pauses and
/// asks the user (unattended runs stop).
struct LoopGuard {
    private var recent: [String] = []
    private var seen: Set<String> = []
    private var sinceProgress = 0

    /// Calls in a row with nothing new tried and nothing changed before asking.
    static let noProgressLimit = 25

    mutating func reset() { recent.removeAll(); sinceProgress = 0 }

    /// After the user chose to continue: start counting again (keeps what was already tried).
    mutating func acknowledge() { recent.removeAll(); sinceProgress = 0 }

    /// Records one finished call. Returns why the agent looks stuck, or nil.
    mutating func note(tool: String, arguments: String, output: String, changedFiles: Bool) -> String? {
        let sig = tool + "|" + Self.digest(arguments)
        let outSig = sig + "|" + Self.digest(String(output.prefix(20_000)))
        let isNew = seen.insert(sig).inserted
        recent.append(outSig)
        if recent.count > 12 { recent.removeFirst(recent.count - 12) }
        sinceProgress = (isNew || changedFiles) ? 0 : sinceProgress + 1
        // Polling a job's output is how the agent waits for a server: give it more room.
        let inARow = tool == "job_output" ? 6 : 3
        if recent.count >= inARow, recent.suffix(inARow).allSatisfy({ $0 == outSig }) {
            return "Nova made the same \(tool) call \(inARow) times in a row with the same result."
        }
        if tool != "job_output", recent.filter({ $0 == outSig }).count >= 4 {
            return "Nova keeps repeating the same \(tool) call (4 of its last \(recent.count) calls) without a different result."
        }
        if sinceProgress >= Self.noProgressLimit {
            return "Nova has made \(sinceProgress) calls in a row without trying anything new or changing any file."
        }
        return nil
    }

    private static func digest(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}
