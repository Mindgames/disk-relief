import Darwin
import Foundation

struct Cleanup {
    let layout: Layout
    let preview: Bool
    var commands: Commands { Commands(layout: layout) }

    func run(manual: Bool = false) throws -> Status {
        try layout.prepare()
        let lock = open(layout.support + "/run.lock", O_NOFOLLOW | O_CLOEXEC | O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            return Status(message: "A check is already running.")
        }

        var status = preview ? Status() : Status.load(layout)
        guard let space = Space.read() else { throw CocoaError(.fileReadUnknown) }
        let now = Date()
        status.checked = now
        status.available = space.available
        if space.available >= space.target { status.recovering = false }
        if space.available < space.trigger { status.recovering = true }

        if !preview {
            if !status.recovering {
                status.message = "Free space is above the cleanup threshold."
                try status.save(layout)
                return status
            }
            let retry = space.available < min(10 * giB, space.trigger / 2) ? 30 * 60.0 : 6 * 60 * 60.0
            if !manual, let last = status.lastPass, now.timeIntervalSince(last) < retry {
                status.message = "Free space remains below target. The next pass is scheduled automatically."
                try status.save(layout)
                return status
            }
        }

        status.lastPass = now
        status.before = space.available
        status.after = nil
        status.actions = []
        status.message = preview ? "Preview only." : "Cleaning eligible data."
        if !preview { try? status.save(layout) }

        let steps: [() -> String] = [
            docker, { spotify() }, { ProjectCaches(layout: layout, preview: preview).run() },
            homebrew, npm, uv, pnpm, go, reviewSummary, backups
        ]
        for step in steps {
            guard let current = Space.read() else { break }
            if !preview && current.available >= space.target { break }
            status.actions.append(step())
            status.available = Space.read()?.available
            status.after = status.available
            if !preview { try? status.save(layout) }
        }
        if !preview {
            if let available = status.available, available >= space.target {
                status.recovering = false
                status.message = "Free space reached the recovery target."
            } else {
                status.message = "Below target. Review worktrees and Docker data for more options."
            }
            try status.save(layout)
        }
        return status
    }

    private func homebrew() -> String {
        cleanFiles("Homebrew downloads", root: "Library/Caches/Homebrew/downloads", depth: 0, days: 7) { _, name in
            name.range(of: "^[a-f0-9]{64}--.+$", options: .regularExpression) != nil && !name.hasSuffix(".incomplete")
        }
    }

    private func go() -> String {
        cleanFiles("Go build cache", root: "Library/Caches/go-build", depth: 1, days: 14) { _, name in
            name.hasSuffix("-a") || name.hasSuffix("-d")
        }
    }

    private func npm() -> String {
        let root = layout.home + "/.npm"
        guard approvedDirectory(root), approvedDirectory(root + "/_cacache"),
              let npm = commands.executable("npm") else { return "npm package cache unavailable." }
        if preview { return "npm package cache is eligible through npm." }
        return result("npm package cache", commands.run(npm, ["cache", "clean", "--force", "--cache", root,
                                                               "--ignore-scripts", "--logs-max=0"], timeout: 60))
    }

    private func uv() -> String {
        let cache = layout.home + "/.cache/uv"
        guard approvedDirectory(cache), let uv = commands.executable("uv") else { return "uv cache unavailable." }
        if metadata(cache + "/.lock") != nil {
            let held = commands.run("/usr/sbin/lsof", ["-nP", cache + "/.lock"], timeout: 5)
            guard held.code == 1, held.output.isEmpty, held.errors.isEmpty else {
                return "uv cache skipped. Cache lock may be in use. Will retry on a later pass."
            }
        }
        if preview { return "uv cache can be checked for unreachable entries." }
        return result("uv cache", commands.run(uv, ["cache", "prune", "--cache-dir", cache, "--offline", "--no-progress"],
                                                timeout: 90, environment: ["UV_LOCK_TIMEOUT": "5"]))
    }

    private func pnpm() -> String {
        let store = layout.home + "/Library/pnpm/store"
        guard approvedDirectory(store), let pnpm = commands.executable("pnpm") else { return "pnpm store unavailable." }
        let options = ["--store-dir", store, "--config.ignore-scripts=true", "--config.manage-package-manager-versions=false"]
        let active = commands.run(pnpm, ["store", "path"] + options, timeout: 8).value
        guard let active, (active as NSString).deletingLastPathComponent == store, approvedDirectory(active) else {
            return "pnpm's active local store could not be verified."
        }
        if preview { return "pnpm can check its active store for unreferenced entries." }
        return result("pnpm store", commands.run(pnpm, ["store", "prune"] + options, timeout: 120))
    }

    private func docker() -> String {
        guard let space = Space.read() else { return "Docker cleanup skipped. Free space unavailable." }
        return LocalDocker(layout: layout).cache(preview: preview, available: space.available)
    }

    private func reviewSummary() -> String {
        let count = Worktrees(layout: layout).paths().count
        let docker = LocalDocker(layout: layout)
        let volumes = docker.volumes(measure: false).map { "\($0.count) unattached anonymous volumes" }
        let images = docker.images().map { "\($0.count) unused images" }
        return "Review only. " + (["\(count) possible linked worktrees"] + [volumes, images].compactMap { $0 })
            .joined(separator: ", ") + "."
    }

    func spotify(now: Date = Date()) -> String {
        let root = "Library/Caches/com.spotify.client/Data"
        guard approvedDirectory(layout.home + "/" + root) else { return "Spotify streaming cache unavailable." }
        let closed = commands.run("/usr/bin/pgrep", ["-ix", "Spotify"], timeout: 5)
        guard closed.code == 1, closed.errors.isEmpty else { return "Spotify cache skipped. Quit Spotify to clean." }
        let opened = commands.run("/usr/sbin/lsof", ["-nP", "-a", "-u", String(layout.uid), "+D", layout.home + "/" + root], timeout: 12)
        guard opened.code == 1, opened.output.isEmpty, opened.errors.isEmpty else {
            return "Spotify cache skipped. Could not confirm it is idle."
        }
        return cleanFiles("Spotify streaming cache", root: root, depth: 1, days: 7, now: now) { path, name in
            let shard = (path as NSString).lastPathComponent
            return shard == name.prefix(2) && name.range(of: "^[0-9a-f]{40}[.]file$", options: .regularExpression) != nil
        }
    }

    private func backups() -> String {
        BackupCleanup(layout: layout, preview: preview).run()
    }

    private func result(_ label: String, _ command: CommandResult) -> String {
        guard command.ok else { return "\(label) cleanup \(command.problem)." }
        let summary = command.output.split(separator: "\n").last(where: { $0.hasPrefix("Total:") })
        return summary.map { "\(label) pruned. \($0)" } ?? "\(label) cleaned."
    }

    private func approvedDirectory(_ path: String) -> Bool {
        guard let target = physicalDirectory(path), let volume = metadata("/System/Volumes/Data") else { return false }
        return target.st_uid == layout.uid && target.st_dev == volume.st_dev
    }

    private func cleanFiles(_ label: String, root: String, depth: Int, days: Int, now: Date = Date(),
                            matches: (String, String) -> Bool) -> String {
        let root = layout.home + "/" + root
        guard approvedDirectory(root), let rootInfo = metadata(root) else { return "\(label) unavailable." }
        let deadline = ProcessInfo.processInfo.systemUptime + 25
        let cutoff = now.addingTimeInterval(-Double(days) * day)
        var count = 0
        var allocated: Int64 = 0

        func walk(_ path: String, remaining: Int) {
            guard let directory = physicalDirectory(path), directory.st_dev == rootInfo.st_dev,
                  directory.st_uid == layout.uid, let children = try? files.contentsOfDirectory(atPath: path) else { return }
            let descriptor = open(path, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
            guard descriptor >= 0 else { return }
            defer { close(descriptor) }
            var opened = stat()
            guard fstat(descriptor, &opened) == 0, opened.st_dev == directory.st_dev,
                  opened.st_ino == directory.st_ino else { return }
            for name in children {
                if ProcessInfo.processInfo.systemUptime > deadline { return }
                if !preview {
                    guard let space = Space.read(), space.available < space.target else { return }
                }
                var entry = stat()
                guard fstatat(descriptor, name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
                      entry.st_uid == layout.uid, entry.st_dev == rootInfo.st_dev else { continue }
                if kind(entry) == S_IFDIR && remaining > 0 && name.count == 2 {
                    walk(path + "/" + name, remaining: remaining - 1)
                } else if kind(entry) == S_IFREG && entry.st_nlink == 1 && isOld(entry, before: cutoff) && matches(path, name) {
                    if preview || unlinkat(descriptor, name, 0) == 0 {
                        count += 1
                        allocated += Int64(entry.st_blocks) * 512
                    }
                }
            }
        }
        walk(root, remaining: depth)
        return "\(label). \(count) files \(preview ? "eligible" : "removed") (\(bytesText(allocated)) allocated)."
    }
}
