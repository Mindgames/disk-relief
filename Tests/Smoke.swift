import Darwin
import Foundation

@main
enum Smoke {
    static func main() throws {
        let small = Space(available: 0, capacity: 128 * giB)
        let medium = Space(available: 0, capacity: 500 * giB)
        let large = Space(available: 0, capacity: 2_000 * giB)
        precondition(small.trigger == 20 * giB && small.target == 30 * giB)
        precondition(medium.trigger == 40 * giB && medium.target == 60 * giB)
        precondition(large.trigger == 80 * giB && large.target == 120 * giB)

        let scratch = URL(fileURLWithPath: "/private/tmp/disk-relief-test-" + UUID().uuidString)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: scratch) }
        let layout = Layout(home: scratch.path, uid: getuid())
        try files.createDirectory(atPath: layout.home + "/Library/Application Support", withIntermediateDirectories: true)
        try layout.prepare()
        let root = layout.managedBackups

        func put(_ name: String, _ content: String) throws {
            try Data(content.utf8).write(to: URL(fileURLWithPath: root + "/" + name))
        }
        try put("archive.zip", "same archive")
        try put("archive-copy.zip", "same archive")
        try put("unique.zip", "unique backup")
        try put("archive-with-attributes.zip", "same archive")
        let tagged = root + "/archive-with-attributes.zip"
        let attribute = Data("keep".utf8)
        precondition(attribute.withUnsafeBytes {
            setxattr(tagged, "com.diskrelief.fixture", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        } == 0)
        for name in ["folder", "folder-copy", "folder-different"] {
            try files.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: false)
            try put(name + "/data", name == "folder-different" ? "different tree" : "same tree")
        }
        precondition(symlink("unique.zip", root + "/symlink.zip") == 0)
        let preview = BackupCleanup(layout: layout, preview: true)
        precondition(preview.run().contains("0 verified"))
        let future = Date().addingTimeInterval(31 * day)
        precondition(preview.run(now: future).contains("2 verified"))
        precondition(tryNumberOfChildren(root) == 8)
        let clean = BackupCleanup(layout: layout, preview: false)
        precondition(clean.run(now: future, reachedTarget: { true }).contains("0 duplicate copies removed"))
        precondition(clean.run(now: future, reachedTarget: { false }).contains("2 duplicate copies removed"))
        precondition(clean.run(now: future, reachedTarget: { false }).contains("0 duplicate copies removed"))
        precondition(tryNumberOfChildren(root) == 6)
        precondition(files.fileExists(atPath: tagged))
        precondition(files.fileExists(atPath: root + "/unique.zip"))
        precondition(files.fileExists(atPath: root + "/folder-different/data"))
        precondition(kind(metadata(root + "/symlink.zip")!) == S_IFLNK)

        let command = Commands(layout: layout)
        let success = command.run("/bin/echo", ["check"])
        precondition(success.ok && success.output == "check\n")
        precondition(command.run("/bin/sleep", ["3"], timeout: 0.1).code == -2)
        print("Disk Relief smoke checks passed.")
    }

    static func tryNumberOfChildren(_ path: String) -> Int { (try? files.contentsOfDirectory(atPath: path).count) ?? -1 }
}
