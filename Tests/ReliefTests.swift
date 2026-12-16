import Darwin
import Foundation

@main
enum ReliefTests {
    static func main() throws {
        let critical = DockerPolicy(available: 3 * giB)
        precondition(critical.hours == 0 && critical.reserveGB == 2)
        precondition(DockerPolicy(available: 20 * giB).reserveGB == 4)
        precondition(DockerPolicy(available: 40 * giB).reserveGB == 8)
        precondition(critical.arguments.contains("type!=exec.cachemount"))
        precondition(!critical.arguments.contains("--all"))
        precondition(critical.arguments.contains("--max-used-space") && !critical.arguments.contains(where: { $0.hasPrefix("until=") }))
        let hash = String(repeating: "a", count: 64)
        func volume(_ name: String, _ date: String, labeled: Bool = true) -> DockerVolume {
            DockerVolume(Name: name, CreatedAt: date, Driver: "local", Scope: "local",
                         Labels: labeled ? ["com.docker.volume.anonymous": ""] : nil, Options: nil, UsageData: nil)
        }
        let date = "2026-11-01T10:00:00Z"
        let old = volume(hash, date)
        precondition(old.matches(old))
        precondition(!old.matches(volume(hash, "2026-11-01T10:00:03Z")))
        precondition(!old.matches(volume(hash, date, labeled: false)))
        precondition(!volume("database", date).anonymous)
        precondition(!DockerImage(Id: "sha256:" + hash, RepoTags: [], Containers: 1, Size: 2, Created: 0).eligible)

        let scratch = "/private/tmp/relief-test-" + UUID().uuidString
        defer { try? files.removeItem(atPath: scratch) }
        let layout = Layout(home: scratch, uid: getuid())
        func directory(_ path: String) throws {
            try files.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        try directory(scratch + "/Library/Application Support")
        try layout.prepare()
        let root = scratch + "/Library/Caches/com.spotify.client/Data/ab"
        try directory(root)
        let file = root + "/ab" + String(repeating: "0", count: 38) + ".file"
        let wrong = root + "/" + String(repeating: "0", count: 40) + ".file"
        let linked = root + "/ab" + String(repeating: "1", count: 38) + ".file"
        for path in [file, wrong, linked, root + "/notes"] {
            try Data("test".utf8).write(to: URL(fileURLWithPath: path))
        }
        precondition(link(linked, scratch + "/hard") == 0)
        precondition(symlink(file, root + "/ab" + String(repeating: "2", count: 38) + ".file") == 0)
        let preview = Cleanup(layout: layout, preview: true)
        let future = Date().addingTimeInterval(8 * day)
        let report = preview.spotify(now: future)
        if report.contains("Quit Spotify") {
            print("Spotify is running. Verified idle guard.")
        } else {
            precondition(report.contains("1 files eligible"), report)
            precondition(preview.spotify().contains("0 files eligible"))
            precondition(metadata(file) != nil)
            let fd = open(file, O_RDONLY)
            precondition(fd >= 0 && preview.spotify(now: future).contains("skipped"))
            close(fd)
            if let space = Space.read(), space.available < space.target {
                let cleaned = Cleanup(layout: layout, preview: false).spotify(now: future)
                precondition(cleaned.contains("1 files removed"), cleaned)
                precondition(metadata(file) == nil && metadata(wrong) != nil && metadata(linked) != nil)
            }
        }

        let main = scratch + "/Projects/demo"
        let tree = scratch + "/.codex/worktrees/1234/demo"
        try directory(main)
        let commands = Commands(layout: layout)
        func git(_ args: [String]) {
            let result = commands.run("/usr/bin/git", ["-C", main, "-c", "user.name=Fixture",
                "-c", "user.email=fixture@example.org", "-c", "commit.gpgSign=false", "-c", "core.hooksPath=/dev/null"] + args)
            precondition(result.ok, result.errors)
        }
        git(["init", "-q"])
        git(["commit", "--allow-empty", "-qm", "fixture"])
        git(["worktree", "add", "-q", "-b", "review-fixture", tree])
        let scanner = Worktrees(layout: layout)
        precondition(scanner.paths() == [tree])
        let initial = scanner.inspect(tree)!
        precondition(initial.reviewable && initial.branch == "review-fixture" && initial.changes == "")
        try Data("unsaved".utf8).write(to: URL(fileURLWithPath: tree + "/notes"))
        precondition(!scanner.trash(initial))
        let changed = scanner.inspect(tree)!
        precondition(changed.detail.contains("local"))
        git(["worktree", "lock", tree])
        precondition(!scanner.inspect(tree)!.reviewable && !scanner.trash(changed))
        precondition(metadata(tree + "/notes") != nil)
        print("Cleanup and review checks passed.")
    }
}
