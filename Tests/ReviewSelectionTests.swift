@main
enum ReviewSelectionTests {
    static func main() {
        var selection = ReviewSelection()
        let rows = ["z", "a", "c", "b", "d"]
        func check(_ row: String, extend: Bool = false, checked: Bool = true) {
            selection.set(row, checked: checked, extend: extend, selectableIDs: rows)
        }
        check("z")
        check("c")
        check("d", extend: true)
        precondition(selection.ids == ["z", "c", "b", "d"])
        check("a", extend: true)
        precondition(selection.ids == Set(rows))
        check("c", checked: false)
        check("d", extend: true, checked: false)
        precondition(selection.ids == Set(rows))
        selection.replace()
        check("d", extend: true)
        precondition(selection.ids == ["d"])
        check("d", checked: false)
        check("a", extend: true)
        precondition(selection.ids == ["a"])
        check("locked", extend: true)
        precondition(selection.ids == ["a"])
        selection.set("d", checked: true, extend: true, selectableIDs: ["a", "b", "d"])
        precondition(selection.ids == ["a", "b", "d"])
        selection.set("z", checked: true, extend: true, selectableIDs: ["z", "c"])
        precondition(selection.ids == ["a", "b", "d", "z"])
        selection.replace(with: ["b"])
        check("z", extend: true)
        precondition(selection.ids == ["b", "z"])
        print("Review range selection checks passed.")
    }
}
