import Darwin
import Foundation

/// File operations for the harness's own tools (they run outside the shell sandbox), safe by construction:
/// - **Confinement:** a model path is split into components; `..` is refused; every folder is opened with
///   `openat(…, O_NOFOLLOW | O_DIRECTORY)` from the project root's descriptor, so a symlink anywhere on the way is
///   refused instead of followed. The folder actually reached is checked again with `F_GETPATH` (the kernel's
///   canonical, correctly-cased path), compared case-insensitively, so case tricks on APFS don't escape either.
/// - **TOCTOU:** the final operation uses the folder descriptor (openat/renameatx_np/fclonefileat), never a path
///   that could be swapped between the check and the use.
/// - **Writes** go to a fresh temp file (O_EXCL) and are renamed over the target: a hard link is replaced, never
///   written through, and a crash leaves either the old or the new file.
/// - **Backup before overwrite:** the old file is cloned (APFS, nearly free) into the protected backups folder.
/// - **Moves** never replace anything (`RENAME_EXCL`). **Delete** moves into the protected trash, keeping the
///   relative path.
/// - The harness's protected folders (`SafetyStore`) are refused even when they are inside the project.
enum SafeFS {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// A location proven to be under `root` (canonical), without following symlinks.
    struct Target {
        let root: String
        let components: [String]
        var rel: String { components.joined(separator: "/") }
        var path: String { components.isEmpty ? root : root + "/" + rel }
        var url: URL { URL(fileURLWithPath: path) }
        var name: String { components.last ?? "" }
        var parent: [String] { Array(components.dropLast()) }
    }

    // MARK: Resolving

    /// Resolves a model-supplied path against `root`. Throws when it's outside, uses `..`, or is protected.
    static func target(_ raw: String, root: URL, forWrite: Bool = true) throws -> Target {
        let rootCanon = SafetyStore.canonical(root.path)
        var p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.contains("\0") else { throw Failure(message: "The path contains a NUL byte.") }
        if p == "~" || p.hasPrefix("~/") { p = SafetyStore.realHome + p.dropFirst() }
        var comps: [String]
        if p.hasPrefix("/") {
            let given = p.split(separator: "/").map(String.init)
            if given.contains("..") { throw Failure(message: "Paths with `..` aren't allowed; use a path inside the project.") }
            let clean = "/" + given.filter { $0 != "." }.joined(separator: "/")
            if let rest = strip(clean, prefix: rootCanon) ?? strip(clean, prefix: root.standardizedFileURL.path) {
                comps = rest
            } else if let rest = strip(SafetyStore.canonical(clean), prefix: rootCanon) {
                // e.g. /var/… vs /private/var/…: the canonical form is inside, but only if no symlink was on the way,
                // which the descriptor walk below checks.
                comps = rest
            } else {
                throw Failure(message: "\(raw) is outside the project folder.")
            }
        } else {
            comps = p.split(separator: "/").map(String.init).filter { $0 != "." }
            if comps.contains("..") { throw Failure(message: "Paths with `..` aren't allowed; use a path inside the project.") }
        }
        if comps.contains(where: { $0.utf8.count > 255 }) { throw Failure(message: "A path component is too long.") }
        let t = Target(root: rootCanon, components: comps)
        if SafetyStore.isProtected(t.path, write: forWrite) {
            throw Failure(message: "\(t.rel) is part of Asteral's protected safety data; it can't be \(forWrite ? "changed" : "read") by the agent.")
        }
        return t
    }

    /// A file outside the project the user approved writing (allow once): its own folder becomes the root, so the
    /// same no-symlink, backup and atomic rules apply. Protected paths are still refused.
    static func outsideTarget(_ url: URL) throws -> Target {
        let parent = SafetyStore.canonical(url.deletingLastPathComponent().path)
        let t = Target(root: parent, components: [url.lastPathComponent])
        guard !url.lastPathComponent.isEmpty, url.lastPathComponent != "..", !SafetyStore.isProtected(t.path, write: true) else {
            throw Failure(message: "\(url.path) is protected; it can't be changed by the agent.")
        }
        return t
    }

    private static func strip(_ path: String, prefix: String) -> [String]? {
        guard SafetyStore.within(path, prefix) else { return nil }
        return String(path.dropFirst(prefix.count)).split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
    }

    /// The kernel's canonical path of an open descriptor.
    static func path(of fd: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return fcntl(fd, F_GETPATH, &buf) == 0 ? String(cString: buf) : nil
    }

    /// Opens the folder `comps` below `root` without following any symlink. Creates missing folders when asked.
    static func openDir(root: String, _ comps: [String], create: Bool) throws -> Int32 {
        var fd = open(root, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Failure(message: "Can't open the project folder (\(String(cString: strerror(errno)))).") }
        for c in comps {
            var next = openat(fd, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0, errno == ENOENT, create {
                if mkdirat(fd, c, 0o755) != 0 && errno != EEXIST { let e = errno; close(fd); throw Failure(message: "Can't create folder \(c): \(String(cString: strerror(e)))") }
                next = openat(fd, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            if next < 0 {
                let e = errno
                close(fd)
                if e == ELOOP || e == ENOTDIR { throw Failure(message: "\(c) on the way is a symlink or a file, which the file tools don't follow. Use the real path.") }
                if e == ENOENT { throw Failure(message: "Folder \(c) doesn't exist.") }
                throw Failure(message: "Can't open \(c): \(String(cString: strerror(e)))")
            }
            close(fd)
            fd = next
        }
        // Belt and braces: where did we really end up?
        guard let real = path(of: fd), SafetyStore.within(real, root) else {
            close(fd); throw Failure(message: "The path leads outside the project folder.")
        }
        return fd
    }

    // MARK: Reading

    struct ReadInfo { let data: Data; let canonical: String; let links: Int }

    /// Reads a file (symlinks are followed for reading only), then checks where the descriptor really points:
    /// never a protected or credential path, and inside `root` when `insideOnly`.
    static func read(_ url: URL, root: URL, insideOnly: Bool, maxBytes: Int = 64 * 1024 * 1024) throws -> ReadInfo {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Failure(message: "\(url.lastPathComponent): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        guard let real = path(of: fd) else { throw Failure(message: "Can't resolve \(url.path).") }
        if SafetyStore.isProtected(real, write: false) {
            Journal.shared.log("read.denied", ["path": url.path, "real": real, "why": "protected"])
            throw Failure(message: "\(url.path) is a protected credential or safety file; the agent can't read it.")
        }
        if insideOnly, !SafetyStore.within(real, SafetyStore.canonical(root.path)) {
            throw Failure(message: "\(url.path) resolves outside the project folder (\(real)).")
        }
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw Failure(message: "Can't stat \(url.path).") }
        if (st.st_mode & S_IFMT) == S_IFDIR { throw Failure(message: "\(url.lastPathComponent) is a folder.") }
        if (st.st_mode & S_IFMT) != S_IFREG { throw Failure(message: "\(url.lastPathComponent) isn't a regular file.") }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        // Never a part of the file: an edit of it would drop the rest.
        guard st.st_size <= maxBytes else {
            throw Failure(message: "\(url.lastPathComponent) is too large (\(st.st_size >> 20) MB; the limit is \(maxBytes >> 20) MB). Use a command to work with it.")
        }
        let data: Data
        do { data = try h.read(upToCount: maxBytes) ?? Data() } catch { throw Failure(message: "Can't read \(url.lastPathComponent): \(error.localizedDescription)") }
        return ReadInfo(data: data, canonical: real, links: Int(st.st_nlink))
    }

    // MARK: Writing

    struct WriteResult { let existed: Bool; let backup: String?; let old: Data? }

    /// Atomically replaces (or creates) a file under `root`, backing up the old one first.
    @discardableResult
    static func write(_ data: Data, to t: Target, session: UUID?, op: String) throws -> WriteResult {
        guard !t.components.isEmpty else { throw Failure(message: "That's the project folder itself, not a file.") }
        let dir = try openDir(root: t.root, t.parent, create: true)
        defer { close(dir) }
        var st = stat()
        var existed = false
        var mode: mode_t = 0o644
        var old: Data?
        var backup: String?
        if fstatat(dir, t.name, &st, AT_SYMLINK_NOFOLLOW) == 0 {
            switch st.st_mode & S_IFMT {
            case S_IFLNK: throw Failure(message: "\(t.rel) is a symlink; the file tools don't write through symlinks.")
            case S_IFDIR: throw Failure(message: "\(t.rel) is a folder.")
            case S_IFREG: break
            default: throw Failure(message: "\(t.rel) isn't a regular file.")
            }
            existed = true
            mode = st.st_mode & 0o7777
            let ofd = openat(dir, t.name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            // No copy, no overwrite: Undo and the Changes tab depend on it.
            guard ofd >= 0 else { throw Failure(message: "Can't read \(t.rel) to keep a copy of it (\(String(cString: strerror(errno)))), so it wasn't changed.") }
            defer { close(ofd) }
            do {
                old = try FileHandle(fileDescriptor: ofd, closeOnDealloc: false).readToEnd() ?? Data()
                backup = try saveBackup(fd: ofd, data: old, rel: t.rel, session: session)
            } catch {
                throw Failure(message: "Couldn't keep a copy of \(t.rel) (\(error.localizedDescription)), so it wasn't changed.")
            }
        }
        let tmp = ".\(t.name.prefix(80)).asteral-\(UUID().uuidString.prefix(8)).tmp"
        let tfd = openat(dir, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard tfd >= 0 else { throw Failure(message: "Can't write \(t.rel): \(String(cString: strerror(errno)))") }
        let ok = data.withUnsafeBytes { buf -> Bool in
            var off = 0
            while off < buf.count {
                let n = Darwin.write(tfd, buf.baseAddress! + off, buf.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        fsync(tfd)
        close(tfd)
        guard ok else { unlinkat(dir, tmp, 0); throw Failure(message: "Writing \(t.rel) failed (disk full?).") }
        // Replace atomically; when the file didn't exist, refuse to clobber something created meanwhile.
        if renameatx_np(dir, tmp, dir, t.name, existed ? 0 : UInt32(RENAME_EXCL)) != 0 {
            let e = errno
            unlinkat(dir, tmp, 0)
            throw Failure(message: "Can't write \(t.rel): \(String(cString: strerror(e)))")
        }
        Journal.shared.log("file.write", session: session, ["op": op, "path": t.path, "existed": existed, "bytes": data.count,
                                                            "backup": backup ?? "", "sha256": Journal.sha(data)])
        return WriteResult(existed: existed, backup: backup, old: old)
    }

    /// Clones the open file into the protected backups folder (copies its bytes across volumes).
    private static func saveBackup(fd: Int32, data: Data?, rel: String, session: UUID?) throws -> String {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let dest = SafetyStore.backups.appendingPathComponent("\(session?.uuidString ?? "app")/\(stamp)-\(UUID().uuidString.prefix(6))/\(rel)")
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dfd = open(dest.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        defer { if dfd >= 0 { close(dfd) } }
        if dfd >= 0, fclonefileat(fd, dfd, dest.lastPathComponent, UInt32(CLONE_NOFOLLOW)) == 0 { return dest.path }
        guard let data else { throw Failure(message: "no backup") }
        try data.write(to: dest, options: .withoutOverwriting)
        return dest.path
    }

    /// Creates a folder (and its parents) under `root`.
    static func makeFolder(_ t: Target, session: UUID?) throws {
        let fd = try openDir(root: t.root, t.components, create: true)
        close(fd)
        Journal.shared.log("file.mkdir", session: session, ["path": t.path])
    }

    // MARK: Moving and deleting

    /// Moves or renames without ever replacing an existing file or folder.
    static func move(_ from: Target, to: Target, session: UUID?) throws {
        guard !from.components.isEmpty, !to.components.isEmpty else { throw Failure(message: "Can't move the project folder itself.") }
        let s = try openDir(root: from.root, from.parent, create: false)
        defer { close(s) }
        var st = stat()
        guard fstatat(s, from.name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure(message: "\(from.rel) doesn't exist.") }
        let d = try openDir(root: to.root, to.parent, create: true)
        defer { close(d) }
        if renameatx_np(s, from.name, d, to.name, UInt32(RENAME_EXCL)) != 0 {
            let e = errno
            if e == EEXIST { throw Failure(message: "\(to.rel) already exists; moves never replace files. Pick another name or delete it first.") }
            throw Failure(message: "Can't move \(from.rel): \(String(cString: strerror(e)))")
        }
        Journal.shared.log("file.move", session: session, ["from": from.path, "to": to.path])
    }

    /// How many files and folders a delete would remove (stops counting at `limit`).
    static func count(_ t: Target, limit: Int = 100_000) -> Int {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: t.path, isDirectory: &isDir) else { return 0 }
        guard isDir.boolValue else { return 1 }
        var n = 1
        let e = FileManager.default.enumerator(atPath: t.path)
        while e?.nextObject() != nil, n < limit { n += 1 }
        return n
    }

    /// "Deletes" by moving into the protected trash at `trash/<session>/<time>/<relative path>`. Returns where it went.
    @discardableResult
    static func trash(_ t: Target, session: UUID?) throws -> String {
        guard !t.components.isEmpty else { throw Failure(message: "Can't delete the project folder itself.") }
        let s = try openDir(root: t.root, t.parent, create: false)
        defer { close(s) }
        var st = stat()
        guard fstatat(s, t.name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure(message: "\(t.rel) doesn't exist.") }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let dest = SafetyStore.trash.appendingPathComponent("\(session?.uuidString ?? "app")/\(stamp)-\(UUID().uuidString.prefix(4))/\(t.rel)")
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let d = open(dest.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard d >= 0 else { throw Failure(message: "Can't open the trash.") }
        defer { close(d) }
        if renameatx_np(s, t.name, d, dest.lastPathComponent, UInt32(RENAME_EXCL)) != 0 {
            guard errno == EXDEV else { throw Failure(message: "Can't delete \(t.rel): \(String(cString: strerror(errno)))") }
            // Another volume: copy into the trash, check it arrived, then remove the original.
            guard let real = path(of: s) else { throw Failure(message: "Can't resolve \(t.rel).") }
            let src = real + "/" + t.name
            if copyfile(src, dest.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW)) != 0 {
                try? FileManager.default.removeItem(at: dest)
                throw Failure(message: "Couldn't move \(t.rel) to the trash on the other disk; nothing was deleted.")
            }
            let want = count(t), got = FileManager.default.fileExists(atPath: dest.path) ? countPath(dest.path) : 0
            guard got >= want else { throw Failure(message: "The trash copy of \(t.rel) is incomplete; nothing was deleted.") }
            try FileManager.default.removeItem(atPath: src)
        }
        Journal.shared.log("file.trash", session: session, ["path": t.path, "trash": dest.path])
        return dest.path
    }

    private static func countPath(_ p: String) -> Int {
        var n = 1
        let e = FileManager.default.enumerator(atPath: p)
        while e?.nextObject() != nil { n += 1 }
        return n
    }
}
