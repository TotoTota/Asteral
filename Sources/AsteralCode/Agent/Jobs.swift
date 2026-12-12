import Foundation

/// Long-running commands (dev servers, watchers) the agent starts with `run_in_background`.
/// Their output streams into the Terminal tab and stays readable by the agent through `job_output`.
@MainActor
final class JobManager: ObservableObject {
    @MainActor
    final class Job: ObservableObject, Identifiable {
        let id: Int
        let command: String
        let started = Date()
        @Published fileprivate(set) var log = ""
        @Published fileprivate(set) var running = true
        @Published fileprivate(set) var exitCode: Int32?
        fileprivate var process: Process?

        init(id: Int, command: String) { self.id = id; self.command = command }

        fileprivate func append(_ text: String) {
            log += text
            if log.count > 300_000 { log = String(log.suffix(200_000)) }
        }

        func tail(_ lines: Int) -> String {
            log.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
        }
    }

    @Published private(set) var jobs: [Job] = []
    private var next = 1

    /// Starts a job inside the session's sandbox. Without one (or without sandbox-exec) nothing starts (fail closed).
    func start(_ command: String, cwd: URL, policy: Sandbox.Policy?) -> Job {
        let job = Job(id: next, command: command)
        next += 1
        let p = Process()
        guard let policy, let cmd = try? Sandbox.command(command, policy: policy) else {
            job.append("Not started: the macOS sandbox isn't available, and Asteral never runs agent commands without it.\n")
            job.running = false
            jobs.append(job)
            return job
        }
        p.executableURL = URL(fileURLWithPath: cmd.0)
        p.arguments = cmd.1
        p.environment = Sandbox.environment(Shell.effectiveEnvironment, policy: policy)
        p.currentDirectoryURL = cwd
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak job] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { job?.append(text) } }
        }
        p.terminationHandler = { [weak job] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    job?.running = false
                    job?.exitCode = proc.terminationStatus
                    job?.append("\n[exited with code \(proc.terminationStatus)]\n")
                }
            }
        }
        do {
            try p.run()
            job.process = p
        } catch {
            job.append("Could not start: \(error.localizedDescription)\n")
            job.running = false
        }
        jobs.append(job)
        return job
    }

    func job(_ id: Int) -> Job? { jobs.first { $0.id == id } }

    /// Stops the job and anything it spawned (npm → node, etc.).
    func stop(_ id: Int) {
        guard let job = job(id), let p = job.process, p.isRunning else { return }
        let pid = p.processIdentifier
        _ = try? Workspace.run("/usr/bin/pkill", ["-TERM", "-P", "\(pid)"], timeout: 3)
        p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
    }

    func stopAll() { jobs.filter(\.running).forEach { stop($0.id) } }

    func remove(_ id: Int) {
        stop(id)
        jobs.removeAll { $0.id == id }
    }
}
