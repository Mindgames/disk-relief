import Darwin
import Foundation

struct Checkout: Identifiable {
    var id: String { path }
    let path: String
    let entry: stat
    let link: stat
    let head: String?
    let branch: String?
    let changes: String?
    let bytes: Int64?

    var reviewable: Bool { head != nil && changes != nil }
    var detail: String {
        guard let head, let changes else { return "Locked or unverifiable • Inspect in Finder" }
        let entries = changes.split(separator: "\0")
        let ignored = entries.filter { $0.hasPrefix("!! ") }.count
        let state = entries.isEmpty ? "Clean" : "\(entries.count - ignored) local • \(ignored) ignored"
        return "\(branch ?? "Detached") • \(head.prefix(10)) • \(state)"
    }
}

struct Worktrees {
    let layout: Layout
    var commands: Commands { Commands(layout: layout) }

    // Find linked checkouts before considering age or Git status. Never enter main repositories.
    func paths() -> [String] {
        let projects = layout.home + "/Projects"
        let codex = layout.home + "/.codex/worktrees"
        guard let device = metadata("/System/Volumes/Data")?.st_dev else { return [] }
        var found: Set<String> = []
        func visit(_ path: String, depth: Int) {
            guard let info = physicalDirectory(path), info.st_uid == layout.uid, info.st_dev == device else { return }
            if let link = metadata(path + "/.git") {
                if kind(link) == S_IFREG && link.st_uid == layout.uid && link.st_nlink == 1 {
                    found.insert(path)
                }
                return
            }
            guard depth > 0, let children = try? files.contentsOfDirectory(atPath: path) else { return }
            for name in children.sorted().prefix(500) where !name.hasPrefix(".") {
                visit(path + "/" + name, depth: depth - 1)
            }
        }
        visit(codex, depth: 2)
        if physicalDirectory(projects) != nil, let children = try? files.contentsOfDirectory(atPath: projects) {
            for name in children.sorted().prefix(300) where !name.hasPrefix(".") {
                let path = projects + "/" + name
                visit(path, depth: name.hasSuffix("-worktrees") || name == "_worktree-leftovers" ? 2 : 0)
                for dir in [".worktrees", "worktrees"] { visit(path + "/" + dir, depth: 2) }
            }
        }
        return found.sorted()
    }

    func inspect(_ path: String, measure: Bool = true) -> Checkout? {
        guard let entry = physicalDirectory(path), let link = metadata(path + "/.git"),
              kind(link) == S_IFREG, link.st_uid == layout.uid, entry.st_uid == layout.uid else { return nil }
        let bytes = measure ? commands.run("/usr/bin/du", ["-skx", path], timeout: 20).value?
            .split(separator: "\t").first.flatMap { Int64($0) }.map { $0 * 1024 } : nil
        let record = git(path, ["worktree", "list", "--porcelain", "-z"]).value?
            .components(separatedBy: "\0\0").dropFirst().map { $0.components(separatedBy: "\0") }
            .first { $0.first == "worktree " + path }
        guard let record, !record.contains(where: { $0.hasPrefix("locked") || $0.hasPrefix("prunable") }),
              let head = record.first(where: { $0.hasPrefix("HEAD ") })?.dropFirst(5),
              git(path, ["rev-parse", "--show-toplevel"]).value == path,
              let status = git(path, ["status", "--porcelain=v1", "-z", "--ignored=matching",
                                      "--untracked-files=normal", "--no-renames", "--ignore-submodules=none"]).value else {
            return Checkout(path: path, entry: entry, link: link, head: nil, branch: nil, changes: nil, bytes: bytes)
        }
        let branch = record.first { $0.hasPrefix("branch refs/heads/") }.map { String($0.dropFirst(18)) }
        return Checkout(path: path, entry: entry, link: link, head: String(head), branch: branch, changes: status, bytes: bytes)
    }

    // The only removal path is an explicit selection in the review window.
    // Keep the whole checkout, including local and ignored files, recoverable in Trash.
    func trash(_ item: Checkout) -> Bool {
        guard item.reviewable, paths().contains(item.path) else { return false }
        let opened = commands.run("/usr/sbin/lsof", ["-nP", "-a", "-u", String(layout.uid), "+D", item.path], timeout: 45)
        guard opened.code == 1, opened.output.isEmpty, opened.errors.isEmpty,
              let current = inspect(item.path, measure: false),
              current.head == item.head, current.branch == item.branch, current.changes == item.changes,
              sameEntry(item.entry, current.entry), sameEntry(item.link, current.link) else { return false }
        do {
            try files.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
            return true
        } catch { return false }
    }

    private func git(_ path: String, _ arguments: [String]) -> CommandResult {
        commands.run("/usr/bin/git", ["-C", path, "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false",
                                     "-c", "core.hooksPath=/dev/null", "-c", "core.fileMode=true", "-c", "core.ignoreStat=false", "-c", "gc.auto=0"] + arguments,
                     timeout: 10, environment: ["GIT_OPTIONAL_LOCKS": "0", "GIT_NO_REPLACE_OBJECTS": "1",
                                                "GIT_TERMINAL_PROMPT": "0", "GIT_ALLOW_PROTOCOL": ""])
    }
}

extension CommandResult {
    var value: String? {
        guard ok, errors.isEmpty else { return nil }
        return output.trimmingCharacters(in: .newlines)
    }
}
