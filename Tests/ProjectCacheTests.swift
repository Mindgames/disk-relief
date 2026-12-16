import Darwin
import Foundation

@main
enum ProjectCacheTests {
    static func main() throws {
        if CommandLine.arguments.contains("--preview") {
            guard let layout = Layout.current else { fatalError() }
            print(ProjectCaches(layout: layout, preview: true).run())
            return
        }
        let scratch = "/private/tmp/disk-relief-projects-" + UUID().uuidString
        defer { try? files.removeItem(atPath: scratch) }
        let layout = Layout(home: scratch, uid: getuid())
        try files.createDirectory(atPath: scratch + "/Library/Application Support", withIntermediateDirectories: true)
        try layout.prepare()
        let commands = Commands(layout: layout)
        let root = scratch + "/Projects"
        let webpack = ".next/cache/webpack/client-development/0.pack"
        func put(_ path: String, _ text: String = "fixture") throws {
            try files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        }
        func repo(_ project: String, _ path: String, ignored: Bool = true) throws -> String {
            let directory = root + "/" + project
            try put(directory + "/package.json", "{}")
            if ignored { try put(directory + "/.gitignore", ".next/\nnode_modules/\n.mypy_cache/\n") }
            precondition(commands.run("/usr/bin/git", ["init", "-q", directory]).ok)
            try put(directory + "/" + path)
            return directory + "/" + path
        }
        let first = try repo("safe", webpack)
        let second = try repo("another", ".next/dev/cache/turbopack/v1/00001.sst")
        let third = try repo("ui", "node_modules/.cache/storybook/1/hash/sb-vite/deps/chunk.js")
        let fourth = try repo("python", ".mypy_cache/3.14/cache.1.db")
        try put(root + "/python/.mypy_cache/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
        let fifth = try repo("other", "node_modules/.cache/webpack/abc/index.pack.gz")
        let keep = root + "/safe/.next/cache/webpack/notes.txt"
        try put(keep)
        let tracked = try repo("tracked", webpack)
        precondition(commands.run("/usr/bin/git", ["-C", root + "/tracked", "add", "-f", "--", webpack]).ok)
        let visible = try repo("visible", webpack, ignored: false)
        let nested = try repo("nested", webpack)
        try put(root + "/nested/.next/cache/webpack/inner/.git")
        let hard = try repo("hard", webpack)
        precondition(link(hard, scratch + "/linked") == 0)
        let soft = try repo("soft", webpack)
        precondition(symlink(keep, soft + ".link") == 0)
        let active = try repo("active", webpack)
        let fd = open(active, O_RDONLY)
        precondition(fd >= 0)
        defer { close(fd) }
        let noTag = try repo("missing-tag", ".mypy_cache/3.14/cache.1.db")
        let inner = try repo("inner", webpack)
        try put(root + "/inner/.next/.git")
        let modified = try repo("recent", webpack)
        try files.setAttributes([.modificationDate: Date().addingTimeInterval(2 * day)], ofItemAtPath: modified)
        let preview = ProjectCaches(layout: layout, preview: true)
        let live = ProjectCaches(layout: layout, preview: false)
        let future = Date().addingTimeInterval(8 * day)
        precondition(preview.run().contains("0 files eligible"))
        let summary = preview.run(now: future)
        precondition(summary.contains("5 files eligible"), summary)
        precondition(live.run(now: future, reachedTarget: { true }).contains("Target reached"))
        for path in [first, second, third, fourth, fifth] { precondition(metadata(path) != nil) }
        let result = live.run(now: future, reachedTarget: { false })
        precondition(result.contains("5 files removed"), result)
        for path in [first, second, third, fourth, fifth] { precondition(metadata(path) == nil) }
        for path in [keep, tracked, visible, nested, hard, soft, active, noTag, inner, modified] { precondition(metadata(path) != nil) }
        print("Project cache checks passed.")
    }
}
