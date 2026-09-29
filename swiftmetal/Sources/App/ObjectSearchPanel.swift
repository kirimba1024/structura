import SwiftUI

struct ObjectSearchPanel: View {
    @ObservedObject var search: ObjectSearchSession
    @ObservedObject var editing: EditingSession
    let session: EditorSession
    @State private var expanded: Bool

    init(search: ObjectSearchSession,editing: EditingSession,session: EditorSession,expanded: Bool = false) {
        self.search = search; self.editing = editing; self.session = session
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        DisclosureGroup("Find objects…",isExpanded: $expanded) {
            VStack(alignment: .leading,spacing: 6) {
                HStack {
                    TextField("Name or ID, e.g. chest",text: $search.text).textFieldStyle(.roundedBorder).onSubmit(find)
                    Button(search.running ? "Stop" : "Find") { search.running ? search.cancel() : find() }
                }
                HStack {
                    Picker("Kind",selection: $search.kind) {
                        ForEach(ObjectSearchKind.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                    Toggle("In selection",isOn: $search.inSelection).disabled(editing.selection == nil)
                }
                PanelNote(search.status)
                if search.stale { PanelNote("The document changed after this search; Find again for current results.") }
                if let result = search.result,!result.matches.isEmpty {
                    results(result)
                }
            }
        }
    }

    private func results(_ result: ObjectSearchResult) -> some View {
        VStack(alignment: .leading,spacing: 6) {
            ScrollView {
                LazyVStack(alignment: .leading,spacing: 0) {
                    ForEach(search.rows) { match in row(match) }
                }
            }.frame(height: 160)
            HStack {
                Button("‹") { search.turnPage(-1) }.disabled(search.page == 0)
                let first = search.page*ObjectSearchSession.pageSize
                Text("\((first+1).formatted())–\((first+search.rows.count).formatted()) of \(result.matches.count.formatted())")
                Button("›") { search.turnPage(1) }.disabled(search.page+1 >= search.pageCount)
            }
            if let match = search.chosen {
                Text(match.identity).font(Appearance.note).lineLimit(3).textSelection(.enabled)
                HStack {
                    Button("Show") { session.look(at: match.position) }
                    Button("Select") { select(match) }.disabled(editing.busy || editing.preview != nil)
                    Button("Inspect") { inspect(match) }.disabled(editing.busy || editing.fileBusy || editing.preview != nil)
                }
            }
        }
    }

    private func row(_ match: ObjectMatch) -> some View {
        Button { search.chosen = match } label: {
            HStack(spacing: 4) {
                Text(match.name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text("\(match.block.x), \(match.block.y), \(match.block.z)").font(Appearance.note)
            }
            .padding(.vertical,2).padding(.horizontal,4)
            .background(search.chosen == match ? Appearance.highlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(match.isCreature ? "Creature · \(match.identity)" : match.identity)
    }

    private func find() {
        search.find(selection: editing.selection,cells: editing.selectedCells,center: session.camera.position)
    }

    private func select(_ match: ObjectMatch) {
        editing.setCorner(match.block,second: false)
        editing.setCorner(match.block,second: true)
    }

    private func inspect(_ match: ObjectMatch) {
        select(match)
        if match.isCreature { editing.inspectEntities(); editing.showsCreatures = true }
        else { editing.inspectBlock(); editing.showsBlockInspector = true }
    }
}
