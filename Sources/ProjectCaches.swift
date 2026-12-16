import Darwin
import Foundation

/// Only generated files in ignored build caches. Never remove a checkout, a
/// dependency install, Next's runtime data, or even an entire cache directory.
struct ProjectCaches {
    let layout: Layout
    let preview: Bool

    private struct Cache {
        let project: String
        let relative: String
        var path: String { project + "/" + relative }

        func generated(_ name: String, in directory: String) -> Bool {
            switch (relative as NSString).lastPathComponent {
            case "webpack":
                return name.range(of: #"^(index|[0-9]+)\.pack(\.(gz|br))?(\.old)?$"#, options: .regularExpression) != nil
            case "turbopack":
                return name == "CURRENT" || name == "LOG" ||
                    name.range(of: #"^[0-9]+\.(meta|sst)$"#, options: .regularExpression) != nil
            case "storybook":
                return (directory.hasSuffix("/sb-vite/deps") && (name.hasSuffix(".js") || name.hasSuffix(".js.map") ||
                    name == "_metadata.json" || name == "package.json")) ||
                    name.hasSuffix("manager-bundle.js")
            case ".mypy_cache":
                return name.hasSuffix(".data.json") || name.hasSuffix(".meta.json") ||
                    name.range(of: #"^cache(\.[0-9]+)?\.db$"#, options: .regularExpression) != nil
            default: return false
            }
        }
    }

    private struct Folder {
        let path: String
        let info: stat
        let entries: [(String, stat)]
    }

    func run(now: Date = Date(), reachedTarget: () -> Bool = {
        Space.read().map { $0.available >= $0.target } ?? true
    }) -> String {
        let cutoff = now.addingTimeInterval(-7 * day)
        let deadline = ProcessInfo.processInfo.systemUptime + 50
        guard let volume = metadata("/System/Volumes/Data") else { return "Project caches unavailable." }
        var count = 0
        var allocated: Int64 = 0
        var limited = false
        var active: [String] = []
        var refresh: TimeInterval = 0
        if !preview && reachedTarget() { return "Project caches. Target reached." }
        let caches = discover(volume.st_dev, cutoff, deadline, limited: &limited)
        cleanup: for cache in caches {
            if ProcessInfo.processInfo.systemUptime >= deadline { limited = true; break }
            if !preview && reachedTarget() { break }
            guard ignored(cache), let folders = inspect(cache, volume.st_dev, cutoff, deadline),
                  folders.contains(where: { !$0.entries.isEmpty }) else { continue }
            if !preview {
                guard ignored(cache), !reachedTarget(), folders.allSatisfy({ folder in
                    guard let current = physicalDirectory(folder.path), sameEntry(current, folder.info) else { return false }
                    return folder.entries.allSatisfy { name, initial in
                        guard let item = metadata(folder.path + "/" + name) else { return false }
                        return sameEntry(initial, item)
                    }
                }) else { continue }
            }
            if ProcessInfo.processInfo.systemUptime >= refresh {
                guard let open = activePaths() else {
                    return "Project caches. \(count) files \(preview ? "eligible" : "removed"). Stopped because open files could not be checked."
                }
                active = open
                refresh = ProcessInfo.processInfo.systemUptime + 2
            }
            guard !active.contains(where: { $0 == cache.project || $0.hasPrefix(cache.project + "/") }) else { continue }
            for folder in folders where !folder.entries.isEmpty {
                if ProcessInfo.processInfo.systemUptime >= deadline { limited = true; break }
                let fd = open(folder.path, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
                guard fd >= 0 else { break }
                defer { close(fd) }
                var opened = stat()
                guard fstat(fd, &opened) == 0, sameEntry(opened, folder.info) else { break }
                for (name, expected) in folder.entries {
                    if ProcessInfo.processInfo.systemUptime >= deadline { limited = true; break cleanup }
                    if !preview && count.isMultiple(of: 128) && reachedTarget() { break cleanup }
                    var item = stat()
                    guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0, sameEntry(expected, item),
                          item.st_nlink == 1, preview || unlinkat(fd, name, 0) == 0 else { continue cleanup }
                    count += 1
                    allocated += Int64(item.st_blocks) * 512
                }
            }
        }
        let result = "Project caches. \(count) files \(preview ? "eligible" : "removed") (\(bytesText(allocated)) allocated)."
        return limited ? result + " Scan limit reached." : result
    }

    private func activePaths() -> [String]? {
        let result = Commands(layout: layout).run("/usr/sbin/lsof", ["-nP", "-a", "-u", String(layout.uid), "-Fn"],
                                                   timeout: 6, limit: 16 * 1_048_576)
        guard result.ok, result.errors.isEmpty, result.output.contains("\nn/") else { return nil }
        let prefix = "n" + layout.home + "/"
        return result.output.split(separator: "\n").compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst()) : nil }
    }

    private func ignored(_ cache: Cache) -> Bool {
        // Do not apply a parent repository's ignores across a nested
        // checkout in .next, node_modules or an intervening directory.
        var parent = cache.project
        for component in cache.relative.split(separator: "/").dropLast() {
            parent += "/" + component
            guard metadata(parent + "/.git") == nil, errno == ENOENT else { return false }
        }
        let commands = Commands(layout: layout)
        let base = ["-C", cache.project, "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false",
                    "-c", "core.hooksPath=/dev/null", "-c", "gc.auto=0", "--no-optional-locks"]
        let check = commands.run("/usr/bin/git", base + ["check-ignore", "-q", "--", cache.relative], timeout: 3)
        guard check.ok, check.errors.isEmpty else { return false }
        // A directory can still contain force-added files even when ignored.
        let listed = commands.run("/usr/bin/git", base + ["ls-files", "--cached", "--others", "--exclude-standard",
            "-z", "--", ":(icase,literal)" + cache.relative], timeout: 3)
        return listed.ok && listed.errors.isEmpty && listed.output.isEmpty
    }

    private func inspect(_ cache: Cache, _ device: dev_t, _ cutoff: Date, _ deadline: TimeInterval) -> [Folder]? {
        var folders: [Folder] = []
        var budget = 40_000
        func visit(_ path: String, depth: Int) -> Bool {
            guard depth <= 20, let info = physicalDirectory(path), info.st_dev == device,
                  info.st_uid == layout.uid, isOld(info, before: cutoff),
                  let names = try? files.contentsOfDirectory(atPath: path), names.count <= budget else { return false }
            budget -= names.count
            var entries: [(String, stat)] = []
            for name in names {
                let child = path + "/" + name
                guard ProcessInfo.processInfo.systemUptime < deadline, name.lowercased() != ".git",
                      let item = metadata(child), item.st_uid == layout.uid, item.st_dev == device,
                      isOld(item, before: cutoff) else { return false }
                if kind(item) == S_IFDIR {
                    guard visit(child, depth: depth + 1) else { return false }
                } else {
                    guard kind(item) == S_IFREG, item.st_nlink == 1 else { return false }
                    if cache.generated(name, in: path) {
                        guard plainMetadata(child, item) else { return false }
                        entries.append((name, item))
                    }
                }
            }
            folders.append(Folder(path: path, info: info, entries: entries))
            return true
        }
        guard visit(cache.path, depth: 0) else { return nil }
        if cache.relative == ".mypy_cache" {
            let tag = cache.path + "/CACHEDIR.TAG"
            guard let info = metadata(tag), kind(info) == S_IFREG, info.st_size <= 4096,
                  let text = try? String(contentsOfFile: tag, encoding: .utf8),
                  text.hasPrefix("Signature: 8a477f597d28d172789f06886806bc55") else { return nil }
        }
        return folders
    }

    private func discover(_ device: dev_t, _ cutoff: Date, _ deadline: TimeInterval, limited: inout Bool) -> [Cache] {
        let skip: Set<String> = ["build", "dist", "target", "out", "vendor", "venv", "Pods", "__pycache__", "coverage",
                                 "fixtures", "node_modules"]
        var candidates: [Cache] = []
        var remaining = 50_000
        func scan(_ path: String, depth: Int) {
            guard remaining > 0, candidates.count < 200, ProcessInfo.processInfo.systemUptime < deadline else {
                limited = true
                return
            }
            remaining -= 1
            guard let dir = metadata(path), kind(dir) == S_IFDIR, dir.st_dev == device, dir.st_uid == layout.uid,
                  let names = try? files.contentsOfDirectory(atPath: path) else { return }
            func consider(_ relative: String) {
                let cache = Cache(project: path, relative: relative)
                if let entry = physicalDirectory(cache.path), entry.st_dev == device, entry.st_uid == layout.uid,
                   isOld(entry, before: cutoff) { candidates.append(cache) }
            }
            if names.contains(".mypy_cache") { consider(".mypy_cache") }
            if names.contains("package.json") {
                if names.contains(".next") {
                    for base in [".next/cache/", ".next/dev/cache/"] {
                        consider(base + "webpack")
                        consider(base + "turbopack")
                    }
                }
                if names.contains("node_modules") {
                    consider("node_modules/.cache/webpack")
                    consider("node_modules/.cache/storybook")
                }
            }
            guard depth > 0 else { return }
            for name in names where (!name.hasPrefix(".") || name == ".worktrees") && !skip.contains(name) {
                if limited { break }
                if ProcessInfo.processInfo.systemUptime >= deadline { limited = true; break }
                let child = path + "/" + name
                if let info = metadata(child), kind(info) == S_IFDIR { scan(child, depth: depth - 1) }
            }
        }
        for root in [layout.home + "/Projects", layout.home + "/.codex/worktrees"] where physicalDirectory(root) != nil {
            scan(root, depth: 5)
        }
        return candidates
    }
}
