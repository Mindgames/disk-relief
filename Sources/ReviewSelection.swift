struct ReviewSelection {
    private(set) var ids = Set<String>()
    private var lastChecked: String?

    mutating func set(_ id: String, checked: Bool, extend: Bool, selectableIDs: [String]) {
        guard let end = selectableIDs.firstIndex(of: id) else { return }
        if extend, let lastChecked, let start = selectableIDs.firstIndex(of: lastChecked) {
            ids.formUnion(selectableIDs[min(start, end)...max(start, end)])
        } else if checked {
            ids.insert(id)
        } else {
            ids.remove(id)
            if lastChecked == id { self.lastChecked = nil }
            return
        }
        lastChecked = id
    }

    mutating func replace(with ids: Set<String> = []) {
        self.ids = ids
        lastChecked = nil
    }
}
