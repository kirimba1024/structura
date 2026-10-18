import Editing
import Inspection
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import SwiftUI

struct ObjectSearchPanel: View {
    @ObservedObject var search: ObjectSearchSession
    @Bindable var editing: EditingSession
    let session: DocumentSession
    let usesPicker: Bool
    let fillsSpace: Bool
    @State private var expanded: Bool

    init(search: ObjectSearchSession,editing: EditingSession,session: DocumentSession,expanded: Bool = false,usesPicker: Bool = false,fillsSpace: Bool = false) {
        self.search = search; self.editing = editing; self.session = session
        self.usesPicker = usesPicker
        self.fillsSpace = fillsSpace
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        DisclosureGroup("Find objects…",isExpanded: $expanded) {
            VStack(alignment: .leading,spacing: 6) {
                HStack {
                    if usesPicker { ResourcePicker(identifier: $search.text,materials: editing.exportMaterials,kind: nil) }
                    else { TextField("Name or ID, e.g. chest",text: $search.text).modifier(PixelTextFieldAppearance()).onSubmit(find) }
                    Button(search.running ? "Stop" : "Find") { search.running ? search.cancel() : find() }
                }
                HStack {
                    Picker("Kind",selection: $search.kind) {
                        ForEach(ObjectSearchKind.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                    Toggle("In selection",isOn: $search.inSelection).disabled(editing.selection == nil)
                }
                PanelNote(search.status)
                if search.kind == .inventory {
                    Toggle("Include saved player profiles",isOn: $search.includesPlayers).disabled(session.players.world == nil)
                    PanelNote("Searches stored item stacks, including nested containers, equipment and EnderItems. Results show the owner and exact NBT path.")
                }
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
            }.frame(height: fillsSpace ? 420 : 160)
            HStack {
                Button("‹") { search.turnPage(-1) }.disabled(search.page == 0)
                let first = search.page*ObjectSearchSession.pageSize
                Text("\((first+1).formatted())–\((first+search.rows.count).formatted()) of \(result.matches.count.formatted())")
                Button("›") { search.turnPage(1) }.disabled(search.page+1 >= search.pageCount)
            }
            if let match = search.chosen {
                Text(match.identity).font(Appearance.note).lineLimit(3).textSelection(.enabled)
                if let item = match.item { Text(item.pathText+(item.slot.map { " · Slot \($0)" } ?? "")).font(Appearance.note).textSelection(.enabled) }
                HStack {
                    Button("Go to") { go(match) }
                    Button("Select") { select(match) }.disabled(editing.busy || editing.preview != nil || search.stale || search.running || match.playerID != nil)
                    Button("Inspect") { inspect(match) }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || search.stale || search.running)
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
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            search.chosen = match
            go(match)
        })
        .hoverHint("Double-click to go to \(match.name) · \(match.identity)")
    }

    private func find() {
        search.find(selection: editing.selection,cells: editing.selectedCells,center: session.camera.position,playersWorld: session.players.world,documentRevision: editing.documentRevision)
    }

    private func select(_ match: ObjectMatch) {
        if let entity = match.entity { editing.selectCreature(entity) }
        else if match.isCreature { editing.selectCreature(at: match.block) }
        else { editing.choose(match.block,extending: false) }
    }

    private func inspect(_ match: ObjectMatch) {
        Task {
            guard session.editing === editing,await search.validate() else { return }
            if let playerID = match.playerID {
                await session.players.reload()
                guard session.editing === editing else { return }
                let loaded = await session.players.choose(playerID)
                guard loaded,session.editing === editing,await search.validate() else { return }
                session.openPlayerDataEditor(focusPath: match.item.map { $0.path+[.key($0.countKey)] })
                return
            }
            select(match)
            await editing.waitForSelection()
            guard session.editing === editing,await search.validate() else { return }
            let path = match.item.map { (match.isCreature ? [.key("Entities"),.index(0)] : [])+$0.path+[.key($0.countKey)] }
            session.openDataEditor(focusPath: path)
        }
    }

    private func go(_ match: ObjectMatch) {
        guard let playerID = match.playerID else { session.goToObject(match.position); return }
        Task {
            await session.players.reload()
            guard session.editing === editing else { return }
            if let player = session.players.players.first(where: { $0.id == playerID }) { session.goToPlayer(player) }
        }
    }
}
