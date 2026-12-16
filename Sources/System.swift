import Darwin
import Foundation

let giB: Int64 = 1 << 30
let day: TimeInterval = 86_400
let appID = "com.mathiasasberg.disk-relief"
let files = FileManager.default

struct Space {
    let available: Int64
    let capacity: Int64

    var trigger: Int64 { min(80 * giB, max(20 * giB, capacity * 8 / 100)) }
    var target: Int64 { trigger + min(40 * giB, max(10 * giB, capacity * 4 / 100)) }

    static func read(_ path: String = "/System/Volumes/Data") -> Space? {
        var volume = statfs()
        guard statfs(path, &volume) == 0, volume.f_blocks > 0 else { return nil }
        return Space(available: Int64(volume.f_bavail) * Int64(volume.f_bsize),
                     capacity: Int64(volume.f_blocks) * Int64(volume.f_bsize))
    }
}

func bytesText(_ value: Int64) -> String {
    if value >= giB { return String(format: "%.1f GiB", Double(value) / Double(giB)) }
    if value >= 1_048_576 { return String(format: "%.1f MiB", Double(value) / 1_048_576) }
    if value >= 1024 { return String(format: "%.1f KiB", Double(value) / 1024) }
    return "\(value) B"
}

struct Layout {
    let home: String
    let uid: uid_t

    static var current: Layout? {
        let uid = getuid()
        guard uid != 0, getuid() == geteuid(), let account = getpwuid(uid),
              let directory = account.pointee.pw_dir else { return nil }
        return Layout(home: String(cString: directory), uid: uid)
    }

    var support: String { home + "/Library/Application Support/Disk Relief" }
    var managedBackups: String { support + "/Redundant Backups" }
    var commandPath: String {
        ["/opt/homebrew/bin", "/opt/homebrew/opt/node@22/bin", "/opt/homebrew/opt/node@24/bin",
         "/usr/local/bin", home + "/.local/bin", home + "/Library/pnpm", "/usr/bin", "/bin"].joined(separator: ":")
    }

    func prepare() throws {
        guard physicalDirectory(home + "/Library/Application Support") != nil else { throw CocoaError(.fileWriteNoPermission) }
        for path in [support, managedBackups] {
            if mkdir(path, 0o700) != 0 && errno != EEXIST { throw CocoaError(.fileWriteNoPermission) }
            guard let info = physicalDirectory(path), info.st_uid == uid,
                  info.st_mode & 0o077 == 0 else { throw CocoaError(.fileWriteNoPermission) }
        }
    }
}

func metadata(_ path: String) -> stat? {
    var info = stat()
    return lstat(path, &info) == 0 ? info : nil
}

func kind(_ info: stat) -> mode_t { info.st_mode & mode_t(S_IFMT) }

func physicalDirectory(_ path: String) -> stat? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    guard String(cString: resolved) == path, let info = metadata(path), kind(info) == S_IFDIR else { return nil }
    return info
}

func isOld(_ info: stat, before: Date) -> Bool {
    max(Double(info.st_mtimespec.tv_sec), Double(info.st_ctimespec.tv_sec),
        Double(info.st_birthtimespec.tv_sec)) < before.timeIntervalSince1970
}

func sameEntry(_ a: stat, _ b: stat) -> Bool {
    a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_mode == b.st_mode && a.st_size == b.st_size &&
    a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
    a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
}

func plainMetadata(_ path: String, _ info: stat) -> Bool {
    guard info.st_flags == 0 else { return false }
    let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
    if length > 0 {
        let provenance = Array("com.apple.provenance".utf8CString)
        guard length == provenance.count else { return false }
        var names = [CChar](repeating: 0, count: length)
        guard listxattr(path, &names, names.count, XATTR_NOFOLLOW) == length, names == provenance else { return false }
    } else if length < 0 { return false }
    errno = 0
    guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return errno == ENOENT || errno == ENOATTR }
    _ = acl_free(UnsafeMutableRawPointer(acl))
    return false
}

struct CommandResult {
    let code: Int32
    let output: String
    let errors: String
    var ok: Bool { code == 0 }

    var problem: String {
        if code == -2 { return "timed out" }
        if code == -3 { return "could not read complete output" }
        return "exit \(code)"
    }
}

struct Commands {
    let layout: Layout

    func executable(_ name: String) -> String? {
        layout.commandPath.split(separator: ":").map { String($0) + "/" + name }
            .first { files.isExecutableFile(atPath: $0) }
    }

    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 15,
             environment additions: [String: String] = [:], limit: Int = 8 * 1_048_576) -> CommandResult {
        let unavailable = CommandResult(code: -1, output: "", errors: "")
        guard let stdout = scratch(), let stderr = scratch() else { return unavailable }
        defer { try? stdout.close(); try? stderr.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: layout.support)
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice
        var environment = ["HOME": layout.home, "PATH": layout.commandPath, "LC_ALL": "C",
                           "TMPDIR": NSTemporaryDirectory()]
        environment.merge(additions) { _, new in new }
        process.environment = environment
        do { try process.run() } catch { return unavailable }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.20)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return CommandResult(code: -2, output: "", errors: "")
        }
        process.waitUntilExit()
        guard let out = read(stdout, limit: limit), let err = read(stderr, limit: limit) else {
            return CommandResult(code: -3, output: "", errors: "")
        }
        return CommandResult(code: process.terminationStatus, output: out, errors: err)
    }

    private func scratch() -> FileHandle? {
        var template = Array((layout.support + "/.command.XXXXXX").utf8CString)
        let descriptor = mkstemp(&template)
        guard descriptor >= 0 else { return nil }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        guard unlink(template) == 0 else { close(descriptor); return nil }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private func read(_ handle: FileHandle, limit: Int) -> String? {
        do {
            guard try handle.seekToEnd() <= limit else { return nil }
            try handle.seek(toOffset: 0)
            return String(data: try handle.read(upToCount: limit + 1) ?? Data(), encoding: .utf8)
        } catch { return nil }
    }
}

struct Status: Codable {
    var checked: Date?
    var lastPass: Date?
    var before: Int64?
    var after: Int64?
    var available: Int64?
    var recovering = false
    var message = "Waiting for the first scheduled check."
    var actions: [String] = []

    static func load(_ layout: Layout) -> Status {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: layout.support + "/status.json")),
              let status = try? JSONDecoder().decode(Status.self, from: data) else { return Status() }
        return status
    }

    func save(_ layout: Layout) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: URL(fileURLWithPath: layout.support + "/status.json"), options: .atomic)
    }
}
