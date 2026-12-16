import CryptoKit
import Darwin
import Foundation

struct BackupCleanup {
    let layout: Layout
    let preview: Bool

    private struct Entry {
        let relativePath: String
        let info: stat
        let digest: SHA256.Digest?
    }

    private struct Copy {
        let path: String
        let entries: [Entry]
        let digest: SHA256.Digest
    }

    func run(now: Date = Date(), reachedTarget: () -> Bool = {
        Space.read().map { $0.available >= $0.target } ?? true
    }) -> String {
        let root = layout.managedBackups
        guard let folder = physicalDirectory(root), let volume = metadata("/System/Volumes/Data"), folder.st_dev == volume.st_dev,
              let names = try? files.contentsOfDirectory(atPath: root) else { return "Managed backup folder unavailable." }
        let cutoff = now.addingTimeInterval(-30 * day)
        let deadline = ProcessInfo.processInfo.systemUptime + 35
        var budget: Int64 = 8 * giB
        let candidates = names.filter { !$0.hasPrefix(".") }.compactMap { name -> (String, stat)? in
            let path = root + "/" + name
            guard let info = metadata(path), isOld(info, before: cutoff) else { return nil }
            return (path, info)
        }.sorted { $0.1.st_mtimespec.tv_sec > $1.1.st_mtimespec.tv_sec }

        var retained: [SHA256.Digest: Copy] = [:]
        var duplicates = 0
        var removed = 0
        for (path, info) in candidates.prefix(100) {
            if ProcessInfo.processInfo.systemUptime > deadline || budget <= 0 { break }
            if !preview && reachedTarget() { break }
            guard let copy = snapshot(path: path, info: info, device: folder.st_dev,
                                      cutoff: cutoff, deadline: deadline, budget: &budget) else { continue }
            if let keeper = retained[copy.digest], stillMatches(keeper), stillMatches(copy) {
                duplicates += 1
                if !preview && discard(copy) { removed += 1 }
            } else {
                retained[copy.digest] = copy
            }
        }
        return "Managed backups. \(preview ? "\(duplicates) verified duplicate copies." : "\(removed) duplicate copies removed.")"
    }

    private func snapshot(path: String, info: stat, device: dev_t, cutoff: Date,
                          deadline: TimeInterval, budget: inout Int64) -> Copy? {
        guard kind(info) == S_IFDIR || kind(info) == S_IFREG else { return nil }
        var failed = false
        var relatives = [""]
        if kind(info) == S_IFDIR {
            guard physicalDirectory(path) != nil,
                  let children = files.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil,
                                                 errorHandler: { _, _ in failed = true; return false }) else { return nil }
            for case let url as URL in children {
                guard ProcessInfo.processInfo.systemUptime < deadline, relatives.count < 12_000,
                      let child = metadata(url.path), child.st_dev == device,
                      kind(child) == S_IFDIR || kind(child) == S_IFREG else { return nil }
                relatives.append(String(url.path.dropFirst(path.count)))
            }
        }
        guard !failed else { return nil }

        var treeHash = SHA256()
        var entries: [Entry] = []
        for relative in relatives.sorted() {
            let absolute = path + relative
            guard ProcessInfo.processInfo.systemUptime < deadline, let item = metadata(absolute),
                  item.st_dev == device, item.st_uid == layout.uid, isOld(item, before: cutoff),
                  plainMetadata(absolute, item) else { return nil }
            let digest: SHA256.Digest?
            switch kind(item) {
            case S_IFDIR:
                guard physicalDirectory(absolute) != nil else { return nil }
                digest = nil
            case S_IFREG:
                guard item.st_nlink == 1, item.st_size <= budget else { return nil }
                budget -= item.st_size
                guard let hash = hashFile(absolute, expected: item, deadline: deadline) else { return nil }
                digest = hash
            default: return nil
            }
            treeHash.update(data: Data("\(relative.utf8.count):\(relative)\0\(item.st_mode)\0\(item.st_gid)\0".utf8))
            if let digest { treeHash.update(data: Data(digest)) }
            entries.append(Entry(relativePath: relative, info: item, digest: digest))
        }
        let copy = Copy(path: path, entries: entries, digest: treeHash.finalize())
        return stillMatches(copy) ? copy : nil
    }

    private func hashFile(_ path: String, expected: stat, deadline: TimeInterval) -> SHA256.Digest? {
        let fd = open(path, O_NOFOLLOW | O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, sameEntry(expected, info) else { return nil }
        var hash = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                hash.update(data: chunk)
            }
        } catch { return nil }
        guard fstat(fd, &info) == 0, sameEntry(expected, info) else { return nil }
        return hash.finalize()
    }

    private func stillMatches(_ copy: Copy) -> Bool {
        copy.entries.allSatisfy { entry in
            let path = copy.path + entry.relativePath
            guard let info = metadata(path) else { return false }
            return sameEntry(entry.info, info)
        }
    }

    private func discard(_ copy: Copy) -> Bool {
        for entry in copy.entries.reversed() {
            let path = copy.path + entry.relativePath
            let parent = (path as NSString).deletingLastPathComponent
            guard let directory = physicalDirectory(parent), directory.st_dev == entry.info.st_dev else { return false }
            let fd = open(parent, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            let name = (path as NSString).lastPathComponent
            var opened = stat()
            var current = stat()
            guard fstat(fd, &opened) == 0, opened.st_dev == directory.st_dev, opened.st_ino == directory.st_ino,
                  fstatat(fd, name, &current, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
            if entry.digest == nil {
                guard current.st_ino == entry.info.st_ino, current.st_dev == entry.info.st_dev,
                      unlinkat(fd, name, AT_REMOVEDIR) == 0 else { return false }
            } else {
                guard sameEntry(entry.info, current), unlinkat(fd, name, 0) == 0 else { return false }
            }
        }
        return true
    }
}
