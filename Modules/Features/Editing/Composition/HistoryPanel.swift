import Editing
import PixelUI
import Meshing
import Document
import SwiftUI

struct HistoryPanel: View {
    @Bindable var editing: EditingSession
    @State private var chosen: Int?
    @State private var expanded: Bool
    @State private var clearing: DocumentHistory?
    let fillsSpace: Bool

    init(editing: EditingSession,expanded: Bool = false,fillsSpace: Bool = false) {
        self.editing = editing
        self.fillsSpace = fillsSpace
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        let history = editing.statusModel.history
        VStack(alignment: .leading,spacing: 4) {
            if let warning = history.capacityWarning { PanelNote(warning) }
            if fillsSpace { Text(historyTitle(history)).font(Appearance.body); contents(history) }
            else { DisclosureGroup(historyTitle(history),isExpanded: $expanded) { contents(history) } }
        }.confirmationDialog("Clear undo and redo history?",isPresented: Binding(get: { clearing != nil },set: { if !$0 { clearing = nil } }),titleVisibility: .visible) {
            Button("Clear history",role: .destructive) {
                if let clearing { editing.clearHistory(clearing) }
                clearing = nil
            }
        } message: {
            Text("Current block and player changes will stay. These actions will no longer be available in Undo or Redo. This does not save the document.")
        }
    }

    private func historyTitle(_ history: DocumentHistory) -> String {
        "History · \(history.entries.count.formatted()) action\(history.entries.count == 1 ? "" : "s")"
    }

    private func contents(_ history: DocumentHistory) -> some View {
        VStack(alignment: .leading,spacing: 4) {
            HistoryRows(history: history,chosen: $chosen) { index in
                row(index,text: index == 0 ? "History start" : history.entries[index-1].summary,history: history)
                    .font(Appearance.body).frame(maxWidth: .infinity).frame(height: 44).hoverHints()
            }
            .frame(height: fillsSpace ? nil : 144)
            .frame(maxHeight: fillsSpace ? .infinity : nil)
            .onChange(of: history.cursor) { _,_ in chosen = nil }
            .onChange(of: history.entries) { _,_ in chosen = nil }
            HStack(spacing: 4) {
                let target = chosen ?? history.cursor
                IconActionButton("clock.arrow.circlepath",title: target == history.cursor ? "Restore chosen state" : title(target: target,cursor: history.cursor),
                    detail: "Choose a history row, then restore that state. Later rows remain available until the next edit. Save writes the resulting accepted contents.",
                    disabledReason: target == history.cursor ? "Choose another history row first" : (target < history.cursor ? EditorCommand.undo : .redo).disabledReason(in: editing)) { editing.restoreHistory(to: target) }
                IconActionButton("trash",title:"Clear history…",detail:"Review clearing the undo history. Accepted document contents stay in memory; this does not save them.") { clearing = history }
                    .disabled(!editing.canClearHistory)
            }
        }
    }

    private func row(_ index: Int,text: String,history: DocumentHistory) -> some View {
        Button { chosen = index } label: {
            HStack(spacing: 4) {
                Text("\(index)").frame(width: 36,alignment: .trailing)
                Text(text).lineLimit(2).fixedSize(horizontal: false,vertical: true)
                Spacer(minLength: 4)
                if history.savedCursor == index { Text("Saved").font(Appearance.note) }
                if history.cursor == index { Text("Now").font(Appearance.note) }
            }
            .padding(.vertical,2).padding(.trailing,4)
            .foregroundStyle(index > history.cursor ? Appearance.secondaryInk : Appearance.ink)
            .background(chosen == index || history.cursor == index ? Appearance.highlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverHint("History state \(index) · "+text+"\nChoose this row, then confirm to return to this state. Later rows stay available until the next edit.").id(index)
    }

    private func title(target: Int,cursor: Int) -> String {
        let count = abs(target-cursor)
        return "\(target < cursor ? "Undo" : "Redo") \(count) action\(count == 1 ? "" : "s")"
    }
}

private struct HistoryRows<Content: View>: NSViewRepresentable {
    let history: DocumentHistory
    @Binding var chosen: Int?
    let row: (Int) -> Content

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> HistoryScrollView {
        let scroll = HistoryScrollView()
        scroll.table.dataSource = context.coordinator; scroll.table.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ view: HistoryScrollView,context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        view.cursor = history.cursor
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        if previous.history != history || context.coordinator.lastChosen != chosen || view.table.numberOfRows == 0 {
            view.table.reloadData()
        }
        if let chosen,(0..<view.table.numberOfRows).contains(chosen) { view.table.selectRowIndexes(IndexSet(integer: chosen),byExtendingSelection: false) }
        else { view.table.deselectAll(nil) }
        context.coordinator.lastChosen = chosen
        if previous.history.cursor != history.cursor || previous.history.entries != history.entries || !context.coordinator.loaded {
            view.reveal = history.cursor; view.needsLayout = true
        }
        context.coordinator.loaded = true
    }

    @MainActor final class Coordinator: NSObject,NSTableViewDataSource,NSTableViewDelegate {
        var parent: HistoryRows
        var loaded = false
        var updating = false
        var lastChosen: Int?
        init(_ parent: HistoryRows) { self.parent = parent }
        func numberOfRows(in tableView: NSTableView) -> Int { parent.history.entries.count+1 }
        func tableView(_ tableView: NSTableView,viewFor tableColumn: NSTableColumn?,row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("history-row")
            let view = tableView.makeView(withIdentifier: identifier,owner: nil) as? NSHostingView<Content> ?? NSHostingView(rootView: parent.row(row))
            view.identifier = identifier; view.rootView = parent.row(row)
            return view
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating,let table = notification.object as? NSTableView,table.selectedRow >= 0 else { return }
            parent.chosen = table.selectedRow
        }
    }
}

private final class HistoryScrollView: NSScrollView {
    let table = NSTableView()
    var cursor = 0
    var reveal: Int?
    private var viewportSize = CGSize.zero
    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true; drawsBackground = true; backgroundColor = NSColor(Appearance.paper)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("history"))
        column.minWidth = 0; column.resizingMask = .autoresizingMask; table.addTableColumn(column)
        table.style = .plain; table.headerView = nil; table.rowHeight = 44; table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none; table.backgroundColor = backgroundColor
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        documentView = table
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        table.tableColumns.first?.width = contentSize.width
        if viewportSize != contentSize { viewportSize = contentSize; reveal = cursor }
        if let reveal {
            if (0..<table.numberOfRows).contains(reveal) { table.scrollRowToVisible(reveal) }
            self.reveal = nil
        }
    }
}
