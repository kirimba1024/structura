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

    init(editing: EditingSession,expanded: Bool = false) {
        self.editing = editing
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        let history = editing.statusModel.history
        VStack(alignment: .leading,spacing: 4) {
            if let warning = history.capacityWarning { PanelNote(warning) }
            DisclosureGroup("History · \(history.entries.count.formatted()) action\(history.entries.count == 1 ? "" : "s")",isExpanded: $expanded) {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading,spacing: 0) {
                            row(0,text: "History start",history: history)
                            ForEach(history.entries) { entry in
                                row(entry.index,text: entry.summary,history: history)
                            }
                        }
                    }
                    .frame(height: 144)
                    .onAppear { scroller.scrollTo(history.cursor,anchor: .center) }
                    .onChange(of: history.cursor) { _,cursor in chosen = nil; scroller.scrollTo(cursor,anchor: .center) }
                    .onChange(of: history.entries.count) { _,_ in chosen = nil }
                }
                if let chosen,chosen != history.cursor {
                    IconActionButton("clock.arrow.circlepath",title: title(target: chosen,cursor: history.cursor),detail: "Restore the document to the chosen history step. Save writes the resulting accepted contents.") { editing.restoreHistory(to: chosen) }
                        .disabled(!(chosen < history.cursor ? EditorCommand.undo : .redo).enabled(in: editing))
                }
                IconActionButton("trash",title:"Clear history…",detail:"Review clearing the undo history. Accepted document contents stay in memory; this does not save them.") { clearing = history }
                    .disabled(!editing.canClearHistory)
            }
        }.confirmationDialog("Clear undo and redo history?",isPresented: Binding(get: { clearing != nil },set: { if !$0 { clearing = nil } }),titleVisibility: .visible) {
            Button("Clear history",role: .destructive) {
                if let clearing { editing.clearHistory(clearing) }
                clearing = nil
            }
        } message: {
            Text("Current block and player changes will stay. These actions will no longer be available in Undo or Redo. This does not save the document.")
        }
    }

    private func row(_ index: Int,text: String,history: DocumentHistory) -> some View {
        Button { chosen = index } label: {
            HStack(spacing: 4) {
                Text("\(index)").frame(width: 36,alignment: .trailing)
                Text(text).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if history.savedCursor == index { Text("Saved").font(Appearance.note) }
                if history.cursor == index { Text("Now").font(Appearance.note) }
            }
            .padding(.vertical,2).padding(.trailing,4)
            .foregroundStyle(index > history.cursor ? Appearance.secondaryInk : Appearance.ink)
            .background(chosen == index || history.cursor == index ? Appearance.highlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).id(index).hoverHint("History state\nChoose this row, then confirm to return to this state. Later rows stay available until the next edit.")
    }

    private func title(target: Int,cursor: Int) -> String {
        let count = abs(target-cursor)
        return "\(target < cursor ? "Undo" : "Redo") \(count) action\(count == 1 ? "" : "s")"
    }
}
