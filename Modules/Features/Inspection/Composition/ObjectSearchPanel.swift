import Editing
import Inspection
import DataUI
import PixelUI
import Voxel
import Meshing
import MapsCore
import WorldModel
import Document
import SwiftUI

struct ObjectSearchPanel: View {
    @ObservedObject var search: ObjectSearchSession
    @Bindable var editing: EditingSession
    let session: DocumentSession
    let usesPicker: Bool
    let fillsSpace: Bool
    let standalone: Bool
    let resultHeight: CGFloat?
    @State private var expanded: Bool

    init(search: ObjectSearchSession,editing: EditingSession,session: DocumentSession,expanded: Bool = false,usesPicker: Bool = false,fillsSpace: Bool = false,standalone: Bool = false,resultHeight: CGFloat? = nil) {
        self.search = search; self.editing = editing; self.session = session
        self.usesPicker = usesPicker
        self.fillsSpace = fillsSpace
        self.standalone = standalone; self.resultHeight = resultHeight
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        Group {
            if standalone { content }
            else { DisclosureGroup("Search",isExpanded: $expanded) { content } }
        }
    }

    private var content: some View {
            VStack(alignment: .leading,spacing: 6) {
                HStack {
                    if usesPicker { ResourcePicker(identifier: $search.text,materials: editing.exportMaterials,kind: nil) }
                    else { TextField("Name, ID or player UUID",text: $search.text).modifier(PixelTextFieldAppearance()).onSubmit(find) }
                    Button(search.running ? "Stop" : "Find") { search.running ? search.cancel() : find() }
                        .disabled(!search.running && search.kinds.isEmpty)
                }
                HStack(spacing: 4) {
                    ForEach(ObjectSearchKind.allCases,id: \.self) { kind in
                        let selected = kind == .all ? search.kinds.count == ObjectSearchKind.selectable.count : search.kinds.contains(kind)
                        Button {
                            if kind == .all { search.kinds = selected ? [] : Set(ObjectSearchKind.selectable) }
                            else if selected { search.kinds.remove(kind) }
                            else { search.kinds.insert(kind) }
                        } label: { Image(systemName: symbol(kind)) }
                            .buttonStyle(PixelButtonStyle(expands: true,selected: selected)).frame(width: 28)
                            .accessibilityLabel(kind.rawValue).accessibilityAddTraits(selected ? .isSelected : [])
                            .disabled(kind == .players && session.players.world == nil && !selected)
                            .hoverHint(kind.rawValue+"\n"+(kind == .players && session.players.world == nil ? "Open a world to search saved player profiles. You can turn off this category here." : "Toggle this category. Other search categories stay selected."))
                    }
                }
                if editing.structure == nil {
                    HStack(spacing: 4) {
                        ForEach(ObjectSearchScope.allCases,id: \.self) { scope in
                            Button(scope.rawValue) { search.scope = scope }
                                .buttonStyle(PixelButtonStyle(expands: true,selected: search.scope == scope))
                        }
                    }.disabled(search.inSelection)
                    PanelNote(search.scope == .nearby
                        ? "Search within 8 chunks of the camera."
                        : "Search saved chunks in the current dimension. Stop keeps the results found so far.")
                }
                Toggle("In selection",isOn: $search.inSelection).disabled(editing.selection == nil && !search.inSelection)
                PanelNote(search.status)
                if search.kinds.contains(.inventory) {
                    Toggle("Include saved player profiles",isOn: $search.includesPlayers).disabled(session.players.world == nil && !search.includesPlayers)
                    PanelNote("Searches stored item stacks, including nested containers, equipment and EnderItems. Results show the owner and exact NBT path.")
                }
                if search.stale { PanelNote("The document changed after this search; Find again for current results.") }
                if let result = search.result,!result.matches.isEmpty {
                    results(result)
                }
            }
    }

    private func symbol(_ kind: ObjectSearchKind) -> String {
        switch kind {
        case .all: "square.grid.2x2"
        case .creatures: "pawprint"
        case .items: "leaf"
        case .blocks: "cube"
        case .blockData: "shippingbox"
        case .inventory: "archivebox"
        case .players: "person"
        }
    }

    private func results(_ result: ObjectSearchResult) -> some View {
        VStack(alignment: .leading,spacing: 6) {
            ScrollView {
                LazyVStack(alignment: .leading,spacing: 0) {
                    ForEach(search.rows) { match in row(match) }
                }
            }.frame(height: resultHeight ?? (fillsSpace ? 420 : 160))
            HStack {
                Button("‹") { search.turnPage(-1) }.disabled(search.page == 0)
                let first = search.page*ObjectSearchSession.pageSize
                Text("\((first+1).formatted())–\((first+search.rows.count).formatted()) of \(result.matches.count.formatted())")
                Button("›") { search.turnPage(1) }.disabled(search.page+1 >= search.pageCount)
            }
            if let match = search.chosen {
                Text(match.identity).font(Appearance.note).lineLimit(3).textSelection(.enabled)
                if let dimension = match.dimension { Text(dimension).font(Appearance.note) }
                if let item = match.item { Text(item.pathText+(item.slot.map { " · Slot \($0)" } ?? "")).font(Appearance.note).textSelection(.enabled) }
                HStack {
                    Button("Go to") { go(match) }.disabled(search.stale)
                    Button("Select") {
                        let generation = search.generation
                        Task { _ = await session.selectSearchResult(match,editing: editing,generation: generation) }
                    }.disabled(editing.busy || editing.preview != nil || search.stale || match.playerID != nil)
                    Button("Inspect") { inspect(match) }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || search.stale)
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
        search.find(selection: editing.selection,cells: editing.selectedCells,center: session.camera.position,playersWorld: session.players.world,dimension: session.dimensionID,documentRevision: editing.documentRevision)
    }

    private func inspect(_ match: ObjectMatch) {
        let generation = search.generation
        Task {
            guard await search.validate(generation: generation),session.editing === editing else { return }
            if let playerID = match.playerID {
                await session.players.loadIfNeeded()
                guard session.editing === editing else { return }
                let loaded = await session.players.choose(playerID)
                guard loaded,await search.validate(generation: generation),session.editing === editing else { return }
                session.openPlayerDataEditor(focusPath: match.item.map { $0.path+[.key($0.countKey)] },tab: match.item == nil ? .properties : .fields)
                return
            }
            guard await session.selectSearchResult(match,editing: editing,generation: generation) else { return }
            let path = match.item.map { (match.isCreature ? [.key("Entities"),.index(0)] : [])+$0.path+[.key($0.countKey)] }
            session.openDataEditor(focusPath: path)
        }
    }

    private func go(_ match: ObjectMatch) {
        let generation = search.generation
        Task { await session.goToSearchResult(match,editing: editing,generation: generation) }
    }
}

extension DocumentSession {
    func selectSearchResult(_ match: ObjectMatch,editing: EditingSession,generation: UInt64? = nil) async -> Bool {
        let search = editing.search,request = generation ?? editing.search.generation
        guard await search.validate(generation: request),self.editing === editing,canNavigateWorkspace,
              !editing.busy,editing.preview == nil,!editing.brushModel.strokeActive,match.playerID == nil else { return false }
        if let entity = match.entity { editing.selectCreature(entity) }
        else if match.isCreature { editing.selectCreature(at: match.block) }
        else { editing.choose(match.block,extending: false) }
        await editing.waitForSelection()
        guard await search.validate(generation: request),self.editing === editing,canNavigateWorkspace else { return false }
        return true
    }

    func goToSearchResult(_ match: ObjectMatch,editing: EditingSession,generation: UInt64? = nil) async {
        let search = editing.search
        let request = generation ?? search.generation
        guard await search.validate(generation: request),self.editing === editing,canNavigateWorkspace else { return }
        guard let playerID = match.playerID else {
            closeTools(); await goToObject(match.position,entity: match.entity)?.value; return
        }
        await players.loadIfNeeded()
        guard self.editing === editing else { return }
        let chosen = await players.choose(playerID)
        guard chosen,await search.validate(generation: request),self.editing === editing,let player = players.selected else { return }
        closeTools(); await goToPlayer(player)?.value
    }
}
