import Document
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct HistoryPanel: View {
    private struct Timeline {
        let history: DocumentHistory
        let entries: [HistoryEntry]
        let cursor: Int
        let saved: Int?

        init(_ history: DocumentHistory) {
            self.history = history
            let entries = history.recordedActions
            self.entries = entries
            cursor = entries.prefix { $0.index <= history.cursor }.count
            saved = history.savedCursor.map { state in entries.prefix { $0.index <= state }.count }
        }

        func entry(at row: Int) -> HistoryEntry? { row == 0 ? nil : entries[row - 1] }

        func restoreIndex(at row: Int) -> Int {
            if row == cursor { return history.cursor }
            if row == 0 { return 0 }
            if row == saved, let savedCursor = history.savedCursor { return savedCursor }
            return row < entries.count ? entries[row].index - 1 : history.entries.count
        }
    }

    private enum RowSelection {
        case start
        case entry(HistoryEntry)
    }

    @Bindable var editing: EditingSession
    @State private var chosen: RowSelection?
    @State private var clearing: DocumentHistory?
    @State private var browsedPage: Int?
    let maximumRowsHeight: CGFloat
    let showsHeader: Bool
    let frame: @MainActor (BlockSelection) -> Void

    init(editing: EditingSession, maximumRowsHeight: CGFloat = 144, showsHeader: Bool = true, frame: @escaping @MainActor (BlockSelection) -> Void = { _ in }) {
        self.editing = editing
        self.maximumRowsHeight = maximumRowsHeight
        self.showsHeader = showsHeader
        self.frame = frame
    }

    var body: some View {
        let history = editing.statusModel.history
        let timeline = Timeline(history)
        VStack(alignment: .leading, spacing: 4) {
            if showsHeader {
                HStack(spacing: 4) {
                    Text("History").font(Appearance.body).frame(maxWidth: .infinity, alignment: .leading)
                    HistoryActionCount(count: timeline.entries.count)
                }
            }
            contents(timeline)
        }.confirmationDialog(
            "Clear undo and redo history?", isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible
        ) {
            Button("Clear history", role: .destructive) {
                if let clearing { editing.clearHistory(clearing) }
                clearing = nil
            }
        } message: {
            Text("Current block and player changes will stay. These actions will no longer be available in Undo or Redo. This does not save the document.")
        }
        .onDisappear { editing.closeHistoryInspection() }
    }

    private func contents(_ timeline: Timeline) -> some View {
        let history = timeline.history
        let selected = chosenRow(timeline) ?? timeline.cursor
        let target = timeline.restoreIndex(at: selected)
        let entry = timeline.entry(at: selected)
        let compensations = history.activeCompensations
        let compensation = entry?.commandID.flatMap { compensations[$0] }
        let direction = compensation?.compensation?.direction.opposite ?? .undo
        let failure = editing.statusModel.historyFailure
        let rowHeight: CGFloat = 44
        let rowCount = timeline.entries.count + 1
        let budget =
            maximumRowsHeight - (editing.inspectedHistoryEntry == nil ? 0 : 76) - (history.capacityWarning == nil ? 0 : 52)
            - (failure == nil ? 0 : 68)
        let fits = min(6, max(1, Int(budget / rowHeight)))
        let pageSize = rowCount <= fits ? fits : min(fits, max(1, Int((budget - Appearance.controlHeight - 4) / rowHeight)))
        let page = ListPage(index: browsedPage ?? selected / pageSize, total: rowCount, size: pageSize)
        return VStack(alignment: .leading, spacing: 4) {
            PixelActionGroup {
                commandButton(.undo)
                commandButton(.redo)
                IconActionButton(
                    CommandIcon.inspect.symbol, title: "Inspect this action",
                    detail:
                        "Frame this operation and show a read-only preview. Double-click its row for the same view. The history cursor and Redo stay unchanged.",
                    disabledReason: entry?.canInspect != true
                        ? "Choose an action with a spatial history record" : !editing.canNavigateHistory ? "Finish the current edit or preview first" : nil
                ) {
                    if let entry { inspect(entry) }
                }
                IconActionButton(
                    direction == .undo ? "arrow.uturn.backward.circle" : "arrow.uturn.forward.circle", title: direction.title,
                    detail: direction == .undo
                        ? "Reverse this action and keep later independent changes." : "Reapply this action and keep later independent changes.",
                    disabledReason: selectiveRestriction(entry, compensation: compensation, cursor: history.cursor)
                ) {
                    if let entry { changeOnly(entry, direction: direction) }
                }
                IconActionButton(
                    "clock.arrow.circlepath", title: "Restore to this state",
                    detail: restoreDetail(row: selected, target: target, cursor: history.cursor),
                    disabledReason: target == history.cursor
                        ? "Choose another history row first" : (target < history.cursor ? EditorCommand.undo : .redo).disabledReason(in: editing)
                ) { editing.restoreHistory(to: target) }
                IconActionButton(
                    "trash", title: "Clear history…",
                    detail: "Review clearing the undo history. Accepted document contents stay in memory; this does not save them."
                ) { clearing = history }
                .disabled(!editing.canClearHistory)
            }
            HistoryRows(
                history: history, rows: page.rows, cursorRow: timeline.cursor,
                enabled: editing.canNavigateHistory, followsCursor: browsedPage == nil && chosenRow(timeline) == nil,
                chosen: Binding(get: { selected }, set: { select($0, in: timeline) })
            ) { index in
                row(index, timeline: timeline, selected: index == selected, compensations: compensations)
                    .font(Appearance.body).frame(maxWidth: .infinity).frame(height: rowHeight).hoverHints()
            }
            .frame(height: CGFloat(min(rowCount, pageSize)) * rowHeight)
            ListPageControls(page, subject: "history") { browsedPage = $0 }
                .onChange(of: history.entries) { _, _ in
                    if chosen != nil, chosenRow(timeline) == nil {
                        chosen = nil
                        browsedPage = nil
                    }
                }
            if let entry = editing.inspectedHistoryEntry {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Preview · " + entry.label).lineLimit(1)
                        Text(editing.historyInspectionDetail).font(Appearance.note).lineLimit(3)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    IconActionButton(
                        "xmark", title: "Close operation preview · Esc",
                        detail: "Close this read-only view. No edit is applied; the history cursor and Redo stay unchanged."
                    ) { editing.closeHistoryInspection() }
                }.frame(height: 72, alignment: .top).background(Appearance.input)
            }
            if let warning = history.capacityWarning {
                ContentSizedScrollView(maximumHeight: 48) { PanelNote(warning).hoverHint(warning) }
            }
            if let failure {
                ContentSizedScrollView(maximumHeight: 64) { PanelNote(failure).foregroundStyle(.red).hoverHint(failure) }
            }
        }
    }

    private func row(_ index: Int, timeline: Timeline, selected: Bool, compensations: [UUID: HistoryEntry]) -> some View {
        let entry = timeline.entry(at: index)
        let text = entry?.summary ?? "History start"
        let compensation = entry?.commandID.flatMap { compensations[$0] }
        let direction = compensation?.compensation?.direction.opposite ?? .undo
        let undone = direction == .redo
        let reason = selectiveRestriction(entry, compensation: compensation, cursor: timeline.history.cursor)
        let now = timeline.cursor == index
        let saved = timeline.restoreIndex(at: index) == timeline.history.savedCursor
        return Button {
            select(index, in: timeline)
        } label: {
            HStack(spacing: 4) {
                Text("\(timeline.entries.count)").hidden()
                    .overlay(alignment: .trailing) { Text("\(index)") }
                    .monospacedDigit().accessibilityHidden(true)
                Text(entry?.label ?? "History start").strikethrough(undone).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    if let entry, entry.countsBlocks, entry.changedBlocks > 0 {
                        Text(entry.changedBlocks.formatted()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    }
                    if saved || now {
                        HStack(spacing: Appearance.grid) {
                            if saved { Text("Saved") }
                            if now { Text("Now") }
                        }
                    }
                }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            }.padding(.horizontal, 4).frame(height: 40)
                .foregroundStyle(index > timeline.cursor ? Appearance.secondaryInk : Appearance.ink)
                .background(selected ? Appearance.highlight : Appearance.input)
                .border(selected ? Appearance.accent : Appearance.muted.opacity(0.6), width: 1)
                .padding(.vertical, 2).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { _ in if let entry { inspect(entry) } })
            .contextMenu {
                if let entry {
                    Button("Inspect this action") { inspect(entry) }.disabled(!editing.canNavigateHistory || !entry.canInspect)
                    Button(direction.title) { changeOnly(entry, direction: direction) }
                        .disabled(reason != nil)
                        .help(reason ?? "")
                }
            }
            .hoverHint(
                "History state \(index) · " + text
                    + (undone ? "\nSelectively undone." : "")
                    + (undone && reason == nil ? " Choose Redo this action only to reapply it." : "")
                    + "\nDouble-click to frame a read-only operation preview. Restore returns to this state."
                    + (saved ? "\nSaved state." : "") + (now ? "\nCurrent state." : "")
            )
            .accessibilityLabel(
                "History state \(index) · " + text + (saved ? " · Saved state" : "")
                    + (now ? " · Current state" : "") + (undone ? " · Selectively undone" : "")
            )
            .accessibilityAddTraits(selected ? .isSelected : []).id(index)
    }

    private func chosenRow(_ timeline: Timeline) -> Int? {
        switch chosen {
        case .start: return 0
        case .entry(let entry):
            return timeline.entries.firstIndex { $0 == entry || entry.commandID != nil && $0.commandID == entry.commandID }.map { $0 + 1 }
        case nil: return nil
        }
    }

    private func select(_ index: Int, in timeline: Timeline) {
        guard (0...timeline.entries.count).contains(index) else { return }
        let entry = timeline.entry(at: index)
        chosen = entry.map(RowSelection.entry) ?? .start
        if let inspected = editing.inspectedHistoryEntry, inspected.commandID != entry?.commandID {
            editing.closeHistoryInspection()
        }
    }

    private func inspect(_ entry: HistoryEntry) {
        guard editing.canNavigateHistory, entry.canInspect else { return }
        chosen = .entry(entry)
        editing.inspectHistory(entry, frame: frame)
    }

    private func selectiveRestriction(_ entry: HistoryEntry?, compensation: HistoryEntry?, cursor: Int) -> String? {
        guard let entry, entry.commandID != nil else { return "Choose an applied action first" }
        if entry.index > cursor { return "Use Redo to reach this action" }
        if let restriction = (compensation ?? entry).selectiveRestriction {
            return restriction.message(for: compensation?.compensation?.direction.opposite ?? .undo)
        }
        return editing.canNavigateHistory ? nil : "Finish the current edit or preview first"
    }

    private func changeOnly(_ entry: HistoryEntry, direction: HistoryCompensation.Direction) {
        chosen = .entry(entry)
        editing.changeOnlyHistory(entry, direction: direction)
    }

    @ViewBuilder private func commandButton(_ command: EditorCommand) -> some View {
        let hint = command.hint(in: editing) + (command == .undo ? "\nRight-click for Undo all to History start, independently of Saved." : "")
        let button = IconActionButton(command.symbol, hint: hint, disabledReason: command.disabledReason(in: editing)) { command.perform(in: editing) }
        if command == .undo {
            button.contextMenu {
                Button("Undo all to History start") {
                    guard EditorCommand.undo.disabledReason(in: editing) == nil else { return }
                    editing.restoreHistory(to: 0)
                }.disabled(EditorCommand.undo.disabledReason(in: editing) != nil)
                    .help(
                        "Return to the start of available history. Later actions remain available for Redo until the next edit."
                    )
            }
        } else {
            button
        }
    }

    private func restoreDetail(row: Int, target: Int, cursor: Int) -> String {
        guard target != cursor else { return "Select another row to restore a different history state." }
        return "Return to history state \(row). Later rows remain available until the next edit."
    }
}

struct HistoryActionCount: View {
    let count: Int
    var body: some View {
        Text("\(count.formatted()) action\(count == 1 ? "" : "s")").font(Appearance.note).monospacedDigit()
    }
}

private struct HistoryRows<Content: View>: NSViewRepresentable {
    let history: DocumentHistory
    let rows: Range<Int>
    let cursorRow: Int
    let enabled: Bool
    let followsCursor: Bool
    @Binding var chosen: Int
    let row: (Int) -> Content

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> HistoryScrollView {
        let scroll = HistoryScrollView()
        scroll.table.dataSource = context.coordinator
        scroll.table.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ view: HistoryScrollView, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        let cursorInPage = rows.contains(cursorRow) ? cursorRow - rows.lowerBound : nil
        let selectedInPage = rows.contains(chosen) ? chosen - rows.lowerBound : -1
        view.automaticRow = followsCursor ? cursorInPage : nil
        let offset = view.contentView.bounds.origin
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        if previous.history != history || previous.rows != rows || previous.enabled != enabled || context.coordinator.lastChosen != chosen
            || view.table.numberOfRows == 0
        {
            view.table.reloadData()
        }
        if view.table.selectedRow != selectedInPage {
            if selectedInPage < 0 {
                view.table.deselectAll(nil)
            } else {
                view.table.selectRowIndexes(IndexSet(integer: selectedInPage), byExtendingSelection: false)
            }
        }
        context.coordinator.lastChosen = chosen
        if !followsCursor {
            view.reveal = nil
            if view.contentView.bounds.origin != offset {
                view.contentView.scroll(to: view.contentView.constrainBoundsRect(CGRect(origin: offset, size: view.contentView.bounds.size)).origin)
                view.reflectScrolledClipView(view.contentView)
            }
        } else if previous.history.cursor != history.cursor || previous.history.entries != history.entries || !previous.followsCursor
            || !context.coordinator.loaded
        {
            view.reveal = cursorInPage
            view.needsLayout = true
        }
        context.coordinator.loaded = true
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: HistoryRows
        var loaded = false
        var updating = false
        var lastChosen: Int?
        init(_ parent: HistoryRows) { self.parent = parent }
        func numberOfRows(in tableView: NSTableView) -> Int { parent.rows.count }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("history-row")
            let content = parent.row(parent.rows.lowerBound + row)
            let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSHostingView<Content> ?? NSHostingView(rootView: content)
            view.identifier = identifier
            view.rootView = content
            return view
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView, table.selectedRow >= 0 else { return }
            parent.chosen = parent.rows.lowerBound + table.selectedRow
        }
    }
}

private final class HistoryScrollView: NSScrollView {
    let table = NSTableView()
    var automaticRow: Int?
    var reveal: Int?
    private var viewportSize = CGSize.zero
    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true
        drawsBackground = true
        backgroundColor = NSColor(Appearance.paper)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("history"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.style = .plain
        table.headerView = nil
        table.rowHeight = 44
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.backgroundColor = backgroundColor
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        documentView = table
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        table.tableColumns.first?.width = contentSize.width
        if viewportSize != contentSize {
            viewportSize = contentSize
            reveal = automaticRow
        }
        if let reveal {
            if (0..<table.numberOfRows).contains(reveal) { table.scrollRowToVisible(reveal) }
            self.reveal = nil
        }
    }
}
