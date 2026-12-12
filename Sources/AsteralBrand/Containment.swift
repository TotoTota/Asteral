import Darwin
import Foundation

/// Keeps everything macOS frameworks write for the apps inside the Asteral folder.
///
/// URLSession's cache and cookie store, WebKit's website data, saved window state and preferences all live under
/// the user's Library and temp folders by default. At launch each app re-executes itself once with
/// `CFFIXED_USER_HOME` (the home Foundation and AppKit use for ~/Library) and `TMPDIR` pointing into
/// `data/macos-home` and `data/tmp`, so those files land in the Asteral folder instead. What can't be redirected
/// (Metal's shader cache in the per-user cache folder) is removed when the app quits, along with anything an older
/// version left outside.
public enum Containment {
    /// The user's real home, whatever CFFIXED_USER_HOME says.
    public static var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    public static var isContained: Bool { ProcessInfo.processInfo.environment["ASTERAL_CONTAINED"] == "1" }

    /// Call first thing at launch. Returns only when already contained; otherwise the process is replaced.
    public static func enter(root: URL) {
        guard !isContained else { return }
        let home = root.appendingPathComponent("data/macos-home", isDirectory: true)
        let tmp = root.appendingPathComponent("data/tmp", isDirectory: true)
        let fm = FileManager.default
        for d in [home.appendingPathComponent("Library/Preferences"), home.appendingPathComponent("Library/Caches"), tmp] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        guard let exe = Bundle.main.executablePath else { return }
        var env = ProcessInfo.processInfo.environment
        env["CFFIXED_USER_HOME"] = home.path
        env["TMPDIR"] = tmp.path + "/"
        env["ASTERAL_CONTAINED"] = "1"
        let args = CommandLine.arguments.map { strdup($0) } + [nil]
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        execve(exe, args, envp)
        // If exec fails, carry on uncontained rather than not starting at all.
    }

    nonisolated(unsafe) private static var exitNames: [String] = []

    /// Cleans up outside the folder now and again whenever the process ends, by quitting or by exit().
    public static func cleanOutsideNowAndAtExit(names: [String]) {
        cleanOutside(names: names)
        guard exitNames.isEmpty else { exitNames = names; return }
        exitNames = names
        atexit { Containment.cleanOutside(names: Containment.exitNames) }
    }

    /// Removes what the apps (or older versions of them) left outside the Asteral folder: framework caches, web
    /// data, cookies, saved window state, and Metal's shader cache. Only folders named after these apps are touched.
    public static func cleanOutside(names: [String]) {
        let fm = FileManager.default
        let home = realHome
        var dirs: [String] = []
        for n in names {
            dirs += ["\(home)/Library/Caches/\(n)", "\(home)/Library/WebKit/\(n)", "\(home)/Library/HTTPStorages/\(n)",
                     "\(home)/Library/Saved Application State/\(n).savedState", "\(home)/Library/Preferences/\(n).plist"]
            for key in [_CS_DARWIN_USER_TEMP_DIR, _CS_DARWIN_USER_CACHE_DIR] {
                var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
                if confstr(key, &buf, buf.count) > 0 {
                    let base = String(cString: buf)
                    dirs += [base + n, base + n + ".savedState"]
                }
            }
        }
        for d in dirs where fm.fileExists(atPath: d) { try? fm.removeItem(atPath: d) }
        // Crash-reporter bookkeeping for these apps.
        let reporter = "\(home)/Library/Application Support/CrashReporter"
        for f in (try? fm.contentsOfDirectory(atPath: reporter)) ?? [] where names.contains(where: { f.hasPrefix($0 + "_") }) {
            try? fm.removeItem(atPath: reporter + "/" + f)
        }
    }
}
