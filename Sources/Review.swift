import SwiftUI

private enum Category: String, CaseIterable {
    case volumes = "Docker volumes"
    case images = "Docker images"
    case worktrees = "Git worktrees"

    var warning: String {
        switch self {
        case .volumes: return "Unattached anonymous volumes can hold databases. Removal is permanent. Creation date does not indicate last use."
        case .images: return "Unused images may exist only locally. Removal is permanent. Sizes include shared layers."
        case .worktrees: return "Move entire checkouts to Trash, including ignored files and local work. Git registrations remain. Space returns after you empty Trash."
        }
    }
}

private enum ReviewItem: Identifiable {
    case volume(DockerVolume)
    case image(DockerImage)
    case checkout(Checkout)

    var id: String {
        switch self {
        case .volume(let volume): return volume.Name
        case .image(let image): return image.Id
        case .checkout(let item): return item.path
        }
    }
    var title: String {
        switch self {
        case .volume: return "Anonymous • " + id
        case .image(let image): return image.RepoTags?.first ?? "Untagged • " + String(id.prefix(20))
        case .checkout: return (id as NSString).abbreviatingWithTildeInPath
        }
    }
    var date: Date? {
        switch self {
        case .volume(let volume): return ISO8601DateFormatter().date(from: volume.CreatedAt)
        case .image(let image): return Date(timeIntervalSince1970: image.Created)
        case .checkout(let item): return Date(timeIntervalSince1970: Double(item.entry.st_mtimespec.tv_sec))
        }
    }
    var detail: String {
        let stamp = date?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown date"
        switch self {
        case .checkout(let item): return item.detail + " • Folder modified " + stamp
        case .image: return "Created " + stamp + " • " + String(id.prefix(19))
        case .volume: return "Created " + stamp + " • No attached containers"
        }
    }
    var bytes: Int64? {
        switch self {
        case .volume(let volume): return volume.UsageData?.Size
        case .image(let image): return image.Size
        case .checkout(let item): return item.bytes
        }
    }
    var selectable: Bool {
        if case .checkout(let item) = self { return item.reviewable }
        return true
    }
}

// Read the keys locally so holding Space works without a global keyboard monitor.
private final class ReviewWindow: NSWindow {
    private var spaceHeld = false
    private(set) var rangeClick = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown, .keyUp:
            if event.keyCode == 49 { spaceHeld = event.type == .keyDown }
            rangeClick = false
        case .leftMouseDown:
            rangeClick = spaceHeld || event.modifierFlags.contains(.shift)
        default: break
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        spaceHeld = false
        rangeClick = false
        super.resignKey()
    }
}

private struct ReviewView: View {
    let layout: Layout
    @State private var category = Category.volumes
    @State private var items: [ReviewItem] = []
    @State private var selection = ReviewSelection()
    @FocusState private var filtering: Bool
    private var selected: Set<String> { selection.ids }
    @State private var query = ""
    @State private var busy = false
    @State private var progress = ""
    @State private var outcome = ""
    @State private var confirming = false
    @State private var removing = false
    @State private var inspecting: Checkout?

    private var visible: [ReviewItem] {
        query.isEmpty ? items : items.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
        }
    }
    private var chosen: [ReviewItem] { items.filter { selected.contains($0.id) } }
    private var action: String { category == .worktrees ? "Move to Trash" : "Remove Permanently" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Review", selection: $category) {
                ForEach(Category.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden().disabled(removing)
            Text(category.warning).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Filter by name, path or ID", text: $query)
                    .focused($filtering)
                    .onChange(of: query) { _ in selection.replace() }
                Button("Refresh") { reload() }.disabled(busy || removing)
            }
            HStack {
                Text(summary(visible)).font(.headline)
                Spacer()
                if busy || removing { ProgressView().controlSize(.small) }
                Text(progress).font(.callout).foregroundStyle(.secondary)
            }
            List(visible) { item in
                HStack {
                    Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                        let range = category == .worktrees && (NSApp.keyWindow as? ReviewWindow)?.rangeClick == true
                        filtering = false
                        selection.set(item.id, checked: value, extend: range,
                                      selectableIDs: visible.filter(\.selectable).map(\.id))
                    })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).lineLimit(1).truncationMode(.middle)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }.toggleStyle(.checkbox).disabled(!item.selectable || removing || (busy && category == .volumes))
                    Spacer()
                    if case .checkout(let tree) = item {
                        if let changes = tree.changes, !changes.isEmpty {
                            Button("Files") { inspecting = tree }.buttonStyle(.link)
                        }
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.id)])
                        }.buttonStyle(.link)
                    }
                    Text(item.bytes.map(bytesText) ?? "—").monospacedDigit().frame(width: 96, alignment: .trailing)
                }.padding(.vertical, 4).help(item.id)
            }.listStyle(.inset)
            if !outcome.isEmpty { Text(outcome).font(.callout).textSelection(.enabled) }
            HStack {
                if category == .volumes {
                    Button("Select 30+ days old") {
                        let cutoff = Date().addingTimeInterval(-30 * day)
                        selection.replace(with: Set(visible.filter { ($0.date ?? .distantFuture) < cutoff }.map(\.id)))
                    }.disabled(busy || removing)
                }
                if category == .worktrees {
                    Text("Shift-click or hold Space and click to select a range.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Clear") { selection.replace() }.disabled(selected.isEmpty || removing)
                Spacer()
                Text(summary(chosen) + " selected").foregroundStyle(.secondary)
                Button(action + "…", role: .destructive) { confirming = true }
                    .disabled(selected.isEmpty || removing || (busy && category != .worktrees))
            }
        }
        .padding(20).frame(minWidth: 790, minHeight: 510)
        .sheet(item: $inspecting) { tree in
            VStack(alignment: .leading, spacing: 12) {
                Text(tree.path).font(.headline).textSelection(.enabled)
                Text("Git marks untracked paths with ?? and ignored paths with !!. A directory may contain many files.")
                ScrollView {
                    Text((tree.changes ?? "").replacingOccurrences(of: "\0", with: "\n"))
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Done") { inspecting = nil }.keyboardShortcut(.defaultAction)
            }.padding().frame(width: 660, height: 420)
        }
        .onAppear { reload() }
        .onDisappear { generation = UUID() }
        .onChange(of: category) { _ in reload() }
        .alert("\(action) • \(selected.count) items?", isPresented: $confirming) {
            Button("Keep All", role: .cancel) {}
            Button(action, role: .destructive) { remove(chosen) }
        } message: {
            Text(category.warning + (category == .worktrees ? " Check for unpublished commits before emptying Trash." : "") + "\n\n" + chosen.prefix(4).map(\.title).joined(separator: "\n") +
                 (chosen.count > 4 ? "\n… and \(chosen.count - 4) more" : ""))
        }
    }

    private func summary(_ rows: [ReviewItem]) -> String {
        let sizes = rows.compactMap(\.bytes)
        return "\(rows.count) items" + (sizes.isEmpty ? "" : " • " + bytesText(sizes.reduce(0, +)) +
            (sizes.count < rows.count ? " measured" : ""))
    }

    @State private var generation = UUID()
    private func reload(keepingOutcome: Bool = false) {
        let token = UUID()
        generation = token
        selection.replace()
        items = []
        query = ""
        if !keepingOutcome { outcome = "" }
        busy = true
        let tab = category
        progress = tab == .volumes ? "Measuring volumes. This can take a few minutes." : "Scanning…"
        DispatchQueue.global(qos: .utility).async {
            let docker = LocalDocker(layout: layout)
            var rows: [ReviewItem]?
            var note = ""
            switch tab {
            case .volumes:
                if let fast = docker.volumes(measure: false) {
                    let initial = fast.sorted { $0.CreatedAt < $1.CreatedAt }.map(ReviewItem.volume)
                    DispatchQueue.main.async {
                        guard generation == token else { return }
                        items = initial
                    }
                }
                if let volumes = docker.volumes(measure: true) {
                    rows = volumes.map(ReviewItem.volume)
                } else {
                    rows = docker.volumes(measure: false)?.map(ReviewItem.volume)
                    note = "Volume sizes unavailable."
                }
            case .images:
                rows = docker.images()?.map(ReviewItem.image)
            case .worktrees:
                let scanner = Worktrees(layout: layout)
                let paths = scanner.paths()
                var trees: [ReviewItem] = []
                for (index, path) in paths.enumerated() {
                    guard DispatchQueue.main.sync(execute: { token == generation }) else { return }
                    if let tree = scanner.inspect(path) { trees.append(.checkout(tree)) }
                    if index % 5 == 0 {
                        let partial = trees
                        DispatchQueue.main.async {
                            guard token == generation else { return }
                            items = partial
                            progress = "Checked \(index + 1) of \(paths.count)…"
                        }
                    }
                }
                rows = trees
            }
            let scanned = rows ?? []
            let result = scanned.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            let message = rows == nil ? "Docker inventory unavailable. Check Docker Desktop." : note
            DispatchQueue.main.async {
                guard token == generation else { return }
                if tab == .volumes { selection.replace() }
                // Keep the order the user started selecting in when scanning finishes.
                items = tab == .worktrees && !selected.isEmpty ? scanned : result
                progress = message
                busy = false
            }
        }
    }

    private func remove(_ selection: [ReviewItem]) {
        guard !selection.isEmpty else { return }
        generation = UUID()
        busy = false
        removing = true
        progress = "Rechecking selected items…"
        let tab = category
        DispatchQueue.global(qos: .utility).async {
            let docker = LocalDocker(layout: layout)
            let before = Space.read()
            let count: Int
            switch tab {
            case .volumes:
                count = docker.remove(volumes: selection.compactMap { if case .volume(let v) = $0 { return v }; return nil })
            case .images:
                count = docker.remove(images: selection.compactMap { if case .image(let i) = $0 { return i }; return nil })
            case .worktrees:
                let scanner = Worktrees(layout: layout)
                count = selection.filter { if case .checkout(let c) = $0 { return scanner.trash(c) }; return false }.count
            }
            let after = Space.read()
            let verb = tab == .worktrees ? "moved to Trash" : "removed"
            let skipped = count < selection.count ? " Others changed, were busy or could not be removed." : ""
            let space = before.flatMap { first in after.map { " Host free space changed from \(bytesText(first.available)) to \(bytesText($0.available))." } } ?? ""
            DispatchQueue.main.async {
                removing = false
                outcome = "\(count) of \(selection.count) \(verb)." + skipped + space
                reload(keepingOutcome: true)
            }
        }
    }
}

func makeReviewWindow(layout: Layout) -> NSWindow {
    let window = ReviewWindow(contentViewController: NSHostingController(rootView: ReviewView(layout: layout)))
    window.title = "Disk Relief • Review cleanup"
    window.isReleasedWhenClosed = false
    window.setContentSize(NSSize(width: 870, height: 610))
    window.center()
    return window
}
