import AppKit
import DataEditing
import Document
import PixelUI
import SwiftUI
import WorldModel

struct NBTOutlineView: NSViewRepresentable {
    let root: NBT
    let revision: UUID
    let paths: [[NBTPath.Component]]?
    let matches: [NBTRow]?
    @Binding var expanded: Set<[NBTPath.Component]>
    let input: NBTTreeInput
    let choose: (NBTRow, Bool) -> Void
    let accept: (NBTRow) -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = NSOutlineView()
        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("field"))
        name.title = "Field"
        name.width = 180
        name.minWidth = 80
        let value = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("value"))
        value.title = "Value"
        value.width = 180
        value.minWidth = 80
        outline.addTableColumn(name)
        outline.addTableColumn(value)
        outline.outlineTableColumn = name
        outline.headerView = nil
        outline.rowHeight = 22
        outline.indentationPerLevel = 12
        outline.style = .plain
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.allowsMultipleSelection = false
        outline.allowsEmptySelection = true
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.editSelected(_:))
        outline.setAccessibilityLabel("NBT fields")
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = outline
        updateNSView(scroll, context: context)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let outline = scroll.documentView as? NSOutlineView else { return }
        context.coordinator.update(self, outline: outline)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let outline = scroll.documentView as? NSOutlineView else { return }
        outline.delegate = nil
        outline.dataSource = nil
        outline.target = nil
    }

    @MainActor final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate {
        private var owner: NBTOutlineView
        private var nodes: [[NBTPath.Component]: NBTOutlineItemNode] = [:]
        private var rootNode: NBTOutlineItemNode
        private var updating = false
        private var editingID: UUID?
        private var editingInline = false
        private var selection: [NBTPath.Component]?

        init(_ owner: NBTOutlineView) {
            self.owner = owner
            rootNode = NBTOutlineItemNode(path: [], value: owner.root)
        }

        func update(_ next: NBTOutlineView, outline: NSOutlineView) {
            let reload = owner.revision != next.revision || owner.paths != next.paths || owner.matches != next.matches || outline.numberOfRows == 0
            let previousEditing = selection
            let editChanged =
                editingID != next.input.field?.id || selection != next.input.field?.row.path || editingInline != (next.input.field?.inline == true)
            let reveal = selection != next.input.field?.row.path
            owner = next
            updating = true
            defer { updating = false }
            if reload {
                let origin = outline.visibleRect.origin
                nodes = [:]
                rootNode = NBTOutlineItemNode(path: [], value: next.root)
                outline.reloadData()
                if next.matches == nil {
                    for path in next.expanded.sorted(by: { $0.count < $1.count }) {
                        let rootDepth = next.paths?.filter { path.starts(with: $0) }.map(\.count).max() ?? 1
                        let visible =
                            rootDepth >= path.count
                            || (rootDepth..<path.count).allSatisfy { next.expanded.contains(Array(path.prefix($0))) }
                        if visible, let item = node(at: path) { outline.expandItem(item) }
                    }
                }
                outline.enclosingScrollView?.contentView.scroll(to: origin)
            }
            if let path = next.input.field?.row.path, let selected = node(at: path) {
                if reveal, next.matches == nil {
                    for depth in 1..<max(1, path.count) {
                        if let parent = node(at: Array(path.prefix(depth))) { outline.expandItem(parent) }
                    }
                }
                let row = outline.row(forItem: selected)
                if row >= 0 {
                    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    if reveal { outline.scrollRowToVisible(row) }
                } else {
                    outline.deselectAll(nil)
                }
            } else {
                outline.deselectAll(nil)
            }
            if editChanged, !reload {
                for path in Set([previousEditing, next.input.field?.row.path].compactMap { $0 }) {
                    if let item = node(at: path) { outline.reloadItem(item) }
                }
            }
            selection = next.input.field?.row.path
            editingID = next.input.field?.id
            editingInline = next.input.field?.inline == true
            if editChanged, next.input.field?.inline == true, let selection, let item = node(at: selection) {
                let row = outline.row(forItem: item)
                if row >= 0, let cell = outline.view(atColumn: 1, row: row, makeIfNecessary: true) as? NSTableCellView {
                    outline.window?.makeFirstResponder(cell.textField)
                }
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            if let item = item as? NBTOutlineItemNode { return owner.matches == nil ? item.count : 0 }
            return owner.matches?.count ?? owner.paths?.filter { NBTPath(components: $0).value(in: owner.root) != nil }.count ?? rootNode.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if item == nil {
                if let matches = owner.matches { return node(at: matches[index].path)! }
                if let paths = owner.paths {
                    return node(at: paths.filter { NBTPath(components: $0).value(in: owner.root) != nil }[index])!
                }
            }
            let parent = item as? NBTOutlineItemNode ?? rootNode
            let (component, value) = parent.child(index)
            let path = parent.path + [component]
            if let item = nodes[path] { return item }
            let node = NBTOutlineItemNode(path: path, value: value)
            nodes[path] = node
            return node
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            owner.matches == nil && ((item as? NBTOutlineItemNode)?.count ?? 0) > 0
        }

        func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? {
            guard let item = item as? NBTOutlineItemNode else { return nil }
            return tableColumn?.identifier.rawValue == "field" ? item.row.label : item.row.summary
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? NBTOutlineItemNode, let column = tableColumn else { return nil }
            let cell = outlineView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView ?? makeCell(column.identifier)
            let row = item.row
            let editing = column.identifier.rawValue == "value" && row.editable && owner.input.field?.inline == true && owner.input.field?.row.path == row.path
            if let field = cell.textField as? ValueField {
                field.path = row.path
                field.fieldID = editing ? owner.input.field?.id : nil
                field.isEditable = editing
                field.isSelectable = editing
                field.isBezeled = editing
                field.drawsBackground = editing
                field.delegate = self
                field.stringValue = editing ? owner.input.field?.draft ?? "" : column.identifier.rawValue == "field" ? row.label : row.summary
                field.textColor = column.identifier.rawValue == "field" || editing ? .labelColor : .secondaryLabelColor
                field.setAccessibilityLabel(row.pathText)
            }
            cell.toolTip = row.pathText + " · " + NBTOutline.typeName(row.tag)
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let outline = notification.object as? NSOutlineView, outline.selectedRow >= 0,
                let item = outline.item(atRow: outline.selectedRow) as? NBTOutlineItemNode
            else { return }
            owner.choose(item.row, false)
        }

        func outlineViewItemDidExpand(_ notification: Notification) { expansion(notification, expanded: true) }
        func outlineViewItemDidCollapse(_ notification: Notification) { expansion(notification, expanded: false) }

        private func expansion(_ notification: Notification, expanded: Bool) {
            guard !updating, let item = notification.userInfo?["NSObject"] as? NBTOutlineItemNode else { return }
            if expanded { owner.expanded.insert(item.path) } else { owner.expanded.remove(item.path) }
        }

        @objc func editSelected(_ outline: NSOutlineView) {
            guard outline.clickedRow >= 0, let item = outline.item(atRow: outline.clickedRow) as? NBTOutlineItemNode, item.row.editable else { return }
            owner.choose(item.row, true)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? ValueField, owner.input.field?.id == field.fieldID, owner.input.field?.row.path == field.path else {
                return
            }
            owner.input.field?.draft = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? ValueField, owner.input.field?.id == field.fieldID, owner.input.field?.row.path == field.path else { return false }
            if commandSelector == #selector(NSResponder.insertNewline(_:)), let item = node(at: field.path) {
                owner.accept(item.row)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                owner.cancel()
                return true
            }
            return false
        }

        private func node(at path: [NBTPath.Component]) -> NBTOutlineItemNode? {
            if let existing = nodes[path] { return existing }
            guard let value = NBTPath(components: path).value(in: owner.root) else { return nil }
            let item = NBTOutlineItemNode(path: path, value: value)
            nodes[path] = item
            return item
        }

        private func makeCell(_ identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let field = ValueField(labelWithString: "")
            field.font = .systemFont(ofSize: Appearance.bodySize)
            field.lineBreakMode = .byTruncatingTail
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 3),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
    }
}

@MainActor private final class ValueField: NSTextField {
    var path: [NBTPath.Component] = []
    var fieldID: UUID?
}

@MainActor private final class NBTOutlineItemNode: NSObject {
    let path: [NBTPath.Component]
    let value: NBT
    private var keys: [String]?
    var row: NBTRow { NBTOutline.row(value, path: path) }
    var count: Int {
        switch value {
        case .compound(let fields): fields.count
        case .list(_, let values): values.count
        default: 0
        }
    }
    init(path: [NBTPath.Component], value: NBT) {
        self.path = path
        self.value = value
    }
    func child(_ index: Int) -> (NBTPath.Component, NBT) {
        switch value {
        case .compound(let fields):
            if keys == nil { keys = fields.keys.sorted() }
            let key = keys![index]
            return (.key(key), fields[key]!)
        case .list(_, let values): return (.index(index), values[index])
        default: preconditionFailure("An NBT value has no children")
        }
    }
}
