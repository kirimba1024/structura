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
    let maximumRowsHeight: CGFloat
    let showsHeader: Bool

    init(editing: EditingSession,expanded: Bool = false,fillsSpace: Bool = false,maximumRowsHeight: CGFloat = 144,showsHeader: Bool = true) {
        self.editing = editing
        self.fillsSpace = fillsSpace
        self.maximumRowsHeight = maximumRowsHeight
        self.showsHeader = showsHeader
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        let history = editing.statusModel.history
        VStack(alignment: .leading,spacing: 4) {
            if let warning = history.capacityWarning { PanelNote(warning) }
            if !showsHeader { contents(history) }
            else if fillsSpace { Text(historyTitle(history)).font(Appearance.body); contents(history) }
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
            HistoryRows(history: history,chosen: Binding(get: { selectedIndex(history) },set: { chosen = $0 })) { index in
                row(index,text: index == 0 ? "History start" : history.entries[index-1].summary,history: history)
                    .font(Appearance.body).frame(maxWidth: .infinity).frame(height: 44).hoverHints()
            }
            .frame(height: fillsSpace ? nil : min(maximumRowsHeight,CGFloat(history.entries.count+1)*44))
            .frame(maxHeight: fillsSpace ? .infinity : nil)
            .onChange(of: history.cursor) { _,_ in chosen = nil }
            .onChange(of: history.entries) { _,_ in chosen = nil }
            PixelActionGroup {
                commandButton(.undo,history: history)
                commandButton(.redo,history: history)
                let target = selectedIndex(history)
                IconActionButton("clock.arrow.circlepath",title: "Restore to this state",
                    detail: restoreDetail(target: target,cursor: history.cursor),
                    disabledReason: target == history.cursor ? "Choose another history row first" : (target < history.cursor ? EditorCommand.undo : .redo).disabledReason(in: editing)) { editing.restoreHistory(to: target) }
                IconActionButton("trash",title:"Clear history…",detail:"Review clearing the undo history. Accepted document contents stay in memory; this does not save them.") { clearing = history }
                    .disabled(!editing.canClearHistory)
            }
        }
    }

    private func row(_ index: Int,text: String,history: DocumentHistory) -> some View {
        let entry = index > 0 ? history.entries[index-1] : nil
        let selected = selectedIndex(history) == index
        return Button { chosen = index } label: {
            HStack(spacing: 4) {
                Text("\(index)").monospacedDigit().frame(width: 36,alignment: .trailing)
                Text(entry?.label ?? "History start").lineLimit(2).frame(maxWidth: .infinity,alignment: .leading)
                Text(entry?.countsBlocks == true && entry!.changedBlocks > 0 ? entry!.changedBlocks.formatted() : "")
                    .font(Appearance.note).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(width: 40,alignment: .trailing)
                HStack(spacing: 4) {
                    Text("Saved").opacity(history.savedCursor == index ? 1 : 0).frame(width: 32).accessibilityHidden(history.savedCursor != index)
                    Text("Now").opacity(history.cursor == index ? 1 : 0).frame(width: 24).accessibilityHidden(history.cursor != index)
                }.font(.system(size: 10,weight: .medium)).foregroundStyle(Appearance.secondaryInk).frame(width: 64)
            }.padding(.horizontal,4).frame(height: 40)
                .foregroundStyle(index > history.cursor ? Appearance.secondaryInk : Appearance.ink)
                .background(selected ? Appearance.highlight : Appearance.input)
                .border(selected ? Appearance.accent : Appearance.muted.opacity(0.6),width: 1)
                .padding(.vertical,2).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .hoverHint("History state \(index) · "+text+"\nSelect this row without changing the document. Restore to this state is a separate action; later rows remain available until the next edit."
                + (history.savedCursor == index ? "\nSaved state." : "") + (history.cursor == index ? "\nCurrent state." : ""))
            .accessibilityLabel("History state \(index) · "+text+(history.savedCursor == index ? " · Saved state" : "")+(history.cursor == index ? " · Current state" : ""))
            .accessibilityAddTraits(selected ? .isSelected : []).id(index)
    }

    private func selectedIndex(_ history: DocumentHistory) -> Int {
        if let chosen,(0...history.entries.count).contains(chosen) { return chosen }
        return min(history.entries.count,max(0,history.cursor))
    }

    @ViewBuilder private func commandButton(_ command: EditorCommand,history: DocumentHistory) -> some View {
        let hint = command.hint(in: editing)+(command == .undo ? "\nRight-click for Undo all to History start, independently of Saved." : "")
        let button = IconActionButton(command.symbol,hint: hint,disabledReason: command.disabledReason(in: editing)) { command.perform(in: editing) }
        if command == .undo {
            button.contextMenu {
                Button("Undo all to History start") {
                    guard EditorCommand.undo.disabledReason(in: editing) == nil else { return }
                    editing.restoreHistory(to: 0)
                }.disabled(EditorCommand.undo.disabledReason(in: editing) != nil)
                    .help("Undo \(history.cursor) accepted actions to the start of available history. This is independent of Saved; later actions remain available for Redo until the next edit.")
            }
        } else { button }
    }

    private func restoreDetail(target: Int,cursor: Int) -> String {
        let count = abs(target-cursor)
        guard count > 0 else { return "Select another row to restore a different history state. This does not save the document." }
        return "Return to history state \(target) by \(target < cursor ? "undoing" : "redoing") \(count) accepted action\(count == 1 ? "" : "s"). Later rows remain available until the next edit. This does not save the document."
    }
}

private struct HistoryRows<Content: View>: NSViewRepresentable {
    let history: DocumentHistory
    @Binding var chosen: Int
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
        if (0..<view.table.numberOfRows).contains(chosen) { view.table.selectRowIndexes(IndexSet(integer: chosen),byExtendingSelection: false) }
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
        table.allowsMultipleSelection = false; table.allowsEmptySelection = false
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
