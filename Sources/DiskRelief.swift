import AppKit
import Darwin
import Foundation

@main
enum DiskRelief {
    static func main() {
        guard let layout = Layout.current else {
            fputs("Disk Relief must run as the logged-in user.\n", stderr)
            exit(1)
        }
        switch CommandLine.arguments.dropFirst().first {
        case "--scheduled", "--preview", "--clean":
            let preview = CommandLine.arguments[1] == "--preview"
            let manual = CommandLine.arguments[1] == "--clean"
            guard CommandLine.arguments.count == 2 else { exit(64) }
            do {
                let status = try Cleanup(layout: layout, preview: preview).run(manual: manual)
                if preview || manual { printReport(status) }
            } catch {
                fputs("Disk Relief: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        case "--status":
            printReport(Status.load(layout))
            if let space = Space.read() {
                print("Current free space \(bytesText(space.available)). Cleanup starts below \(bytesText(space.trigger)). Target \(bytesText(space.target)).")
            }
        case nil:
            let app = NSApplication.shared
            let controller = MenuController(layout: layout)
            app.delegate = controller
            app.setActivationPolicy(.accessory)
            app.run()
        default:
            fputs("Usage: Disk Relief [--status | --preview | --clean | --scheduled]\n", stderr)
            exit(64)
        }
    }

    private static func printReport(_ status: Status) {
        print(status.message)
        if let checked = status.checked { print("Last check \(checked.formatted(date: .abbreviated, time: .standard)).") }
        if let before = status.before, let after = status.after {
            print("Before \(bytesText(before)). After \(bytesText(after)).")
        }
        for action in status.actions { print(action) }
    }
}

final class MenuController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let layout: Layout
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var timer: Timer?
    private var busy = false
    private var reviewWindow: NSWindow?

    init(layout: Layout) { self.layout = layout }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { return }
        button.image = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Disk Relief")
        button.imagePosition = .imageLeading
        button.toolTip = "Disk Relief"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        review()
        return false
    }

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        let status = Status.load(layout)
        if let space = Space.read() {
            add("\(bytesText(space.available)) free", to: menu)
            add("Cleanup below \(bytesText(space.trigger)) · Target \(bytesText(space.target))", to: menu)
        }
        if let checked = status.checked {
            add("Last checked \(checked.formatted(date: .omitted, time: .shortened))", to: menu)
        }
        add(status.message, to: menu)
        menu.addItem(.separator())
        add("Review Worktrees & Docker…", action: #selector(review), to: menu)
        add(busy ? "Checking…" : "Preview Cleanup…", action: #selector(previewCleanup), to: menu).isEnabled = !busy
        add("Clean Now", action: #selector(cleanNow), to: menu).isEnabled = !busy
        add("View Last Cleanup…", action: #selector(lastCleanup), to: menu)
        add("Open Managed Backups", action: #selector(openBackups), to: menu)
        menu.addItem(.separator())
        add("Quit Menu Bar App", action: #selector(quit), to: menu)
    }

    @discardableResult private func add(_ title: String, action: Selector? = nil, to menu: NSMenu) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
        return entry
    }

    private func refresh() {
        item.button?.title = Space.read().map { " " + bytesText($0.available) } ?? ""
    }

    @objc private func openBackups() {
        do {
            try layout.prepare()
            NSWorkspace.shared.open(URL(fileURLWithPath: layout.managedBackups))
        } catch { alert("Managed backups unavailable", error.localizedDescription) }
    }

    @objc private func review() {
        do { try layout.prepare() } catch { alert("Review unavailable", error.localizedDescription); return }
        if reviewWindow?.isVisible != true { reviewWindow = makeReviewWindow(layout: layout) }
        NSApp.activate(ignoringOtherApps: true)
        reviewWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func previewCleanup() { runCleanup(preview: true) }
    @objc private func cleanNow() { runCleanup(preview: false) }

    private func runCleanup(preview: Bool) {
        guard !busy else { return }
        busy = true
        let layout = layout
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let report = Result { try Cleanup(layout: layout, preview: preview).run(manual: !preview) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.refresh()
                switch report {
                case .success(let status): self.show(status, title: preview ? "Cleanup Preview" : "Cleanup Results")
                case .failure(let error): self.alert("Cleanup unavailable", error.localizedDescription)
                }
            }
        }
    }

    @objc private func lastCleanup() { show(Status.load(layout), title: "Last Cleanup") }

    private func show(_ status: Status, title: String) {
        var lines = [status.message]
        if let date = status.lastPass { lines.append(date.formatted(date: .abbreviated, time: .shortened)) }
        if let before = status.before, let after = status.after {
            lines.append("Free space before \(bytesText(before)) · after \(bytesText(after))")
        }
        lines.append(contentsOf: status.actions)
        alert(title, lines.joined(separator: "\n\n"))
    }

    private func alert(_ title: String, _ details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
