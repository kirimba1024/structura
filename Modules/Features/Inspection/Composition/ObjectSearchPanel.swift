import DataUI
import Document
import Editing
import Formats
import Inspection
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct ObjectSearchPanel: View {
    @ObservedObject var search: ObjectSearchSession
    @Bindable var editing: EditingSession
    let session: DocumentSession
    let fillsSpace: Bool
    let standalone: Bool
    let resultHeight: CGFloat?
    let maximumHeight: CGFloat?
    @State private var controlsHeight: CGFloat = 0
    @State private var actionsHeight: CGFloat = 0
    @State private var expanded: Bool
    @State private var catalog: ResourceBrowserSession?
    @State private var catalogKind = ResourceCatalogKind.block

    init(
        search: ObjectSearchSession, editing: EditingSession, session: DocumentSession, expanded: Bool = false, fillsSpace: Bool = false,
        standalone: Bool = false, resultHeight: CGFloat? = nil, maximumHeight: CGFloat? = nil
    ) {
        self.search = search
        self.editing = editing
        self.session = session
        self.fillsSpace = fillsSpace
        self.standalone = standalone
        self.resultHeight = resultHeight
        self.maximumHeight = maximumHeight
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        Group {
            if standalone {
                content
            } else {
                DisclosureGroup(isExpanded: $expanded) {
                    content
                } label: {
                    HStack {
                        Text("Search")
                        Spacer(minLength: 4)
                    }
                }
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            controls.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { controlsHeight = $0 }
            results(search.result ?? ObjectSearchResult())
        }.frame(maxHeight: maximumHeight, alignment: .top)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(session.players.world == nil ? "Name, ID or UUID" : "Name, ID or player UUID", text: $search.text).modifier(
                    PixelTextFieldAppearance()
                ).onSubmit(find)
                    .hoverHint("Search query\nEnter a name, ID or UUID, or choose a target by picture. Find starts the search.")
                IconActionButton(
                    "square.grid.2x2", title: "Choose search target",
                    detail: "Choose a block, entity, item or world effect by picture. The exact ID fills this query; Find starts the search."
                ) {
                    openCatalog(search.kinds == [.inventory] || search.kinds == [.items] ? .item : search.kinds == [.creatures] ? .entity : .block)
                }.hintPopover(isPresented: Binding(get: { catalog != nil }, set: { if !$0 { catalog = nil } }), arrowEdge: .leading) {
                    if let catalog {
                        ResourceBrowser(
                            browser: catalog, selected: search.text, types: [.block, .entity, .item, .worldEffect],
                            typeSelection: Binding(get: { catalogKind }, set: openCatalog)
                        ) { choice in
                            if session.chooseSearchTarget(choice, editing: editing) { self.catalog = nil }
                        }.id(catalogKind)
                    }
                }
                IconActionButton(
                    search.running ? CommandIcon.stop.symbol : CommandIcon.search.symbol, title: search.running ? "Stop search" : "Find objects · Return",
                    detail: search.running
                        ? "Stop reading more data and keep the results found so far, marked as partial."
                        : "Search the selected categories by name, ID or UUID in "
                            + (search.inSelection ? "the selection." : editing.structure == nil ? "the chosen world area." : "this structure."),
                    disabledReason: !search.running && search.kinds.isEmpty ? "Choose at least one search category." : nil
                ) { search.running ? search.cancel() : find() }
            }
            PixelActionGroup {
                ForEach(ObjectSearchKind.allCases, id: \.self) { kind in
                    let selected = kind == .all ? search.kinds.count == ObjectSearchKind.selectable.count : search.kinds.contains(kind)
                    IconActionButton(
                        symbol(kind), title: kind.rawValue,
                        detail: kind == .players && session.players.world == nil
                            ? "Open a world to search saved player profiles. You can turn off this category here."
                            : "Toggle this category. Other search categories stay selected.",
                        selected: selected,
                        disabledReason: kind == .players && session.players.world == nil && !selected ? "Open a world to search saved player profiles." : nil
                    ) {
                        if kind == .all {
                            search.kinds = selected ? [] : Set(ObjectSearchKind.selectable)
                        } else if selected {
                            search.kinds.remove(kind)
                        } else {
                            search.kinds.insert(kind)
                        }
                    }
                }
                if search.kinds.contains(.inventory) {
                    IconActionButton(
                        "person.crop.rectangle", title: "Include saved player inventories",
                        detail: "Include stored player inventory, equipment, nested containers and Ender chest items in inventory search.",
                        selected: search.includesPlayers,
                        disabledReason: session.players.world == nil && !search.includesPlayers ? "Open a world to include saved player profiles." : nil
                    ) { search.includesPlayers.toggle() }
                }
            }
            SearchScopeActions(search: search, editing: editing)
            PanelNote(currentArea)
            if let target = search.target { PanelNote("Exact \(target.kind.rawValue) ID · \(target.id)") }
            if !search.resultQuery.isEmpty {
                ContentSizedScrollView(maximumHeight: 48) { PanelNote(search.status).hoverHint(search.status) }
            }
            if search.stale { PanelNote("The document changed after this search; Find again for current results.") }
        }
    }

    private var currentArea: String {
        if search.kinds == [.players] { return "Saved player profiles" }
        if search.inSelection { return editing.selection.map { "Selection · " + $0.description } ?? "Select an area before searching" }
        if editing.structure != nil { return "This structure" }
        return search.scope == .wholeWorld ? "Saved chunks · current dimension" : "Within 8 chunks of the camera"
    }

    private var rowsHeight: CGFloat {
        if let maximumHeight { return max(0, maximumHeight - controlsHeight - actionsHeight - 12) }
        return resultHeight ?? (fillsSpace ? 420 : 160)
    }

    private func openCatalog(_ kind: ResourceCatalogKind) {
        catalogKind = kind
        catalog = ResourceBrowserSession(
            materials: editing.exportMaterials, kind: kind == .worldEffect ? "entity" : kind.rawValue,
            accepts: { entry in
                if kind == .worldEffect { return EntityEffect.supports(entry.id) }
                if kind == .entity { return entry.id != "minecraft:player" && !EntityEffect.supports(entry.id) }
                return true
            })
    }

    private func symbol(_ kind: ObjectSearchKind) -> String {
        switch kind {
        case .all: "square.grid.2x2"
        case .creatures: "pawprint"
        case .items: "structura.items"
        case .blocks: "cube"
        case .blockData: "structura.blockdata"
        case .inventory: "archivebox"
        case .players: "person"
        }
    }

    private func results(_ result: ObjectSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ContentSizedScrollView(maximumHeight: rowsHeight) {
                VStack(alignment: .leading, spacing: 4) {
                    if !search.resultArea.isEmpty {
                        Text(search.resultArea).font(Appearance.note).lineLimit(2).hoverHint("Results area\n" + search.resultArea)
                    }
                    resultNavigation(result)
                    ForEach(search.rows) { match in row(match) }
                }
            }.frame(height: maximumHeight == nil ? nil : rowsHeight)
            resultActions.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { actionsHeight = $0 }
        }
    }

    private func resultNavigation(_ result: ObjectSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if result.matches.contains(where: { $0.entity != nil && $0.playerID == nil }) {
                PixelActionGroup {
                    IconActionButton(
                        "checkmark.square", title: "Mark page entities",
                        detail: "Mark the entities on this page. A group supports up to \(EntitySelection.limit) objects; vehicles include their passengers.",
                        enabled: search.canMarkPage
                    ) { search.markPage() }
                    IconActionButton("square", title: "Clear marked entities", detail: "Clear the marks on all result pages.", enabled: !search.marked.isEmpty)
                    { search.clearMarks() }
                    IconActionButton(
                        CommandIcon.select.symbol, title: "Select marked entities",
                        detail: "Select exactly the marked entities for a shared move or deletion. Blocks and unmarked entities stay outside the selection.",
                        disabledReason: groupSelectionUnavailable
                    ) { selectMarkedEntities() }
                    Text("\(search.marked.count) marked").font(Appearance.note)
                }
            }
            if search.pageCount > 1 {
                HStack {
                    IconActionButton(
                        CommandIcon.chevronLeft.symbol, title: "Previous results", detail: "Show the previous page of up to 64 matches.",
                        disabledReason: search.page == 0 ? "This is the first page." : nil
                    ) { search.turnPage(-1) }
                    let first = search.page * ObjectSearchSession.pageSize
                    Text("\((first+1).formatted())–\((first+search.rows.count).formatted()) of \(result.matches.count.formatted())")
                    IconActionButton(
                        CommandIcon.chevronRight.symbol, title: "Next results", detail: "Show the next page of up to 64 matches.",
                        disabledReason: search.page + 1 >= search.pageCount ? "This is the last page." : nil
                    ) { search.turnPage(1) }
                }
            }
        }
    }

    private var resultActions: some View {
        VStack(alignment: .leading, spacing: 6) {
            let match = search.chosen
            PixelActionGroup {
                IconActionButton(
                    CommandIcon.goTo.symbol, title: "Go to result",
                    detail: "Move the camera to this result. A saved player opens its dimension; document data stays unchanged.",
                    disabledReason: match == nil ? "Choose a result first." : search.stale ? "Search again for current results." : nil
                ) { if let match { go(match) } }
                IconActionButton(
                    CommandIcon.select.symbol, title: "Select result", detail: "Select this object in the active document without changing its data.",
                    disabledReason: match == nil
                        ? "Choose a result first."
                        : search.stale
                            ? "Search again for current results."
                            : match?.playerID != nil
                                ? "Use Inspect result to open this saved player profile."
                                : editing.busy ? "Wait for the current operation." : editing.preview != nil ? "Apply or cancel the current preview first." : nil
                ) {
                    guard let match else { return }
                    let generation = search.generation
                    Task { _ = await session.selectSearchResult(match, editing: editing, generation: generation) }
                }
                IconActionButton(
                    CommandIcon.properties.symbol, title: "Inspect result",
                    detail: "Open the shared data editor for this object or saved player. An inventory match opens its exact item field.",
                    disabledReason: match == nil
                        ? "Choose a result first."
                        : search.stale
                            ? "Search again for current results."
                            : editing.busy || editing.fileBusy
                                ? "Wait for the current operation." : editing.preview != nil ? "Apply or cancel the current preview first." : nil
                ) { if let match { inspect(match) } }
            }
            Text(match?.identity ?? "Choose a result").font(Appearance.note).lineLimit(1).frame(height: 16).textSelection(.enabled).hoverHint(
                [match?.identity, match?.dimension, match?.item.map { $0.pathText + ($0.slot.map { " · Slot \($0)" } ?? "") }].compactMap { $0 }.joined(
                    separator: "\n"))
        }
    }

    private func row(_ match: ObjectMatch) -> some View {
        HStack(spacing: 4) {
            if match.entity != nil, match.playerID == nil {
                IconActionButton(
                    search.isMarked(match) ? "checkmark.square.fill" : "square", title: "Mark " + match.name,
                    detail: "Include this entity in the group. Up to \(EntitySelection.limit) entities can move together.",
                    enabled: search.canToggleMark(match),
                    selected: search.isMarked(match)
                ) { search.toggleMark(match) }
            }
            Button {
                search.chosen = match
            } label: {
                HStack(spacing: 4) {
                    if match.playerID != nil {
                        ActionIcon("person.crop.square").frame(width: 24, height: 24)
                    } else {
                        ResourceIcon(
                            match.item?.identity ?? match.identity, kind: match.item != nil ? "item" : match.isCreature ? "entity" : "block",
                            materials: editing.exportMaterials, entity: match.item == nil ? match.entity : nil)
                    }
                    Text(match.name).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    PositionCoordinates(position: SIMD3<Double>(Double(match.block.x), Double(match.block.y), Double(match.block.z)), integral: true)
                }
                .padding(.vertical, 2).padding(.horizontal, 4)
                .background(search.chosen == match ? Appearance.highlight : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    search.chosen = match
                    go(match)
                }
            )
            .hoverHint("Double-click to go to \(match.name) · \(match.identity)")
        }
    }

    private var groupSelectionUnavailable: String? {
        if !session.canNavigateWorkspace { return "Open an active document first." }
        if search.running { return "Wait for the search or stop it before selecting a group." }
        if search.stale { return "Search again for current results." }
        if search.marked.isEmpty { return "Mark the entities to select." }
        if editing.busy || editing.fileBusy { return "Wait for the current operation." }
        if editing.preview != nil { return "Apply or cancel the current preview first." }
        return nil
    }

    private func selectMarkedEntities() {
        let generation = search.generation
        let entities = search.markedEntities
        let marks = search.marked
        Task {
            guard await search.validate(generation: generation), session.editing === editing, session.canNavigateWorkspace else { return }
            do {
                try await editing.selectEntities(
                    entities,
                    current: {
                        search.generation == generation && search.marked == marks && !search.stale && session.editing === editing
                            && session.canNavigateWorkspace
                    })
                session.scenePlayer.clear()
                session.entityTransform.reset()
                session.closeTools()
                session.startSelecting()
            } catch is CancellationError {} catch { editing.fail(error, "Select marked entities") }
        }
    }

    private func find() {
        search.find(
            selection: editing.selection, cells: editing.selectedCells, center: session.camera.position, playersWorld: session.players.world,
            dimension: session.dimensionID, documentRevision: editing.documentRevision)
    }

    private func inspect(_ match: ObjectMatch) {
        let generation = search.generation
        Task {
            guard await search.validate(generation: generation), session.editing === editing else { return }
            if let playerID = match.playerID {
                await session.players.loadIfNeeded()
                guard session.editing === editing else { return }
                let loaded = await session.players.choose(playerID)
                guard loaded, await search.validate(generation: generation), session.editing === editing else { return }
                session.openPlayerDataEditor(focusPath: match.item.map { $0.path + [.key($0.countKey)] }, tab: match.item == nil ? .properties : .fields)
                return
            }
            guard await session.selectSearchResult(match, editing: editing, generation: generation) else { return }
            let path = match.item.map { (match.isCreature ? [.key("Entities"), .index(0)] : []) + $0.path + [.key($0.countKey)] }
            session.openDataEditor(focusPath: path)
        }
    }

    private func go(_ match: ObjectMatch) {
        let generation = search.generation
        Task { await session.goToSearchResult(match, editing: editing, generation: generation) }
    }
}

extension DocumentSession {
    @discardableResult func chooseSearchTarget(_ choice: CatalogChoice, editing: EditingSession) -> Bool {
        guard self.editing === editing, case .resource(let entry, let kind) = choice else { return false }
        let search = editing.search
        let items = search.kinds.intersection([.items, .inventory])
        let kinds: Set<ObjectSearchKind>
        switch kind {
        case "block":
            kinds = !items.isEmpty && search.kinds.isSubset(of: [.items, .inventory]) && entry.kinds.contains("item") ? items : [.blocks]
        case "item": kinds = items.isEmpty ? [.items] : items
        case "entity": kinds = [entry.id == "minecraft:item" ? .items : .creatures]
        default: return false
        }
        guard let resourceKind = ObjectSearchTarget.Kind(rawValue: kind == "block" && kinds.isSubset(of: [.items, .inventory]) ? "item" : kind) else {
            return false
        }
        search.chooseTarget(.init(id: choice.identifier, kind: resourceKind), kinds: kinds)
        return true
    }

    func selectSearchResult(_ match: ObjectMatch, editing: EditingSession, generation: UInt64? = nil) async -> Bool {
        let search = editing.search
        let request = generation ?? editing.search.generation
        guard await search.validate(generation: request), self.editing === editing, canNavigateWorkspace,
            !editing.busy, editing.preview == nil, !editing.brushModel.strokeActive, match.playerID == nil
        else { return false }
        var pickedEntity: WorldEntity?
        if let entity = match.entity {
            editing.selectCreature(entity) { pickedEntity = $0 }
        } else if match.isCreature {
            editing.selectCreature(at: match.block) { pickedEntity = $0 }
        } else {
            editing.choose(match.block, extending: false)
        }
        await editing.waitForSelection(includingEntityShape: false)
        guard await search.validate(generation: request), self.editing === editing, canNavigateWorkspace else { return false }
        if match.entity != nil || match.isCreature {
            guard let pickedEntity, editing.isSelected(pickedEntity) else { return false }
        } else {
            guard editing.selectedEntity == nil, editing.selection == BlockSelection(match.block, match.block) else { return false }
        }
        return true
    }

    func goToSearchResult(_ match: ObjectMatch, editing: EditingSession, generation: UInt64? = nil) async {
        let search = editing.search
        let request = generation ?? search.generation
        guard await search.validate(generation: request), self.editing === editing, canNavigateWorkspace else { return }
        guard let playerID = match.playerID else {
            closeTools()
            await goToObject(match.position, entity: match.entity)?.value
            return
        }
        await players.loadIfNeeded()
        guard self.editing === editing else { return }
        let chosen = await players.choose(playerID)
        guard chosen, await search.validate(generation: request), self.editing === editing, let player = players.selected else { return }
        closeTools()
        await goToPlayer(player)?.value
    }
}

struct SearchScopeActions: View {
    @ObservedObject var search: ObjectSearchSession
    @Bindable var editing: EditingSession

    private enum Area: String {
        case nearby = "Nearby"
        case dimension = "This dimension"
        case structure = "This structure"
        case selection = "In selection"
    }

    private var area: Area {
        if search.inSelection { return .selection }
        if editing.structure != nil { return .structure }
        return search.scope == .nearby ? .nearby : .dimension
    }

    var body: some View {
        let choices: [Area] = (editing.structure == nil ? [.nearby, .dimension] : [.structure]) + (editing.selection == nil ? [] : [.selection])
        PixelPicker(
            title: "Search area", selection: Binding(get: { area }, set: choose), values: choices, label: { $0.rawValue }
        ).fixedSize()
            .hoverHint("Search area · " + area.rawValue + "\n" + detail)
    }

    private func choose(_ value: Area) {
        guard value != .selection || editing.selection != nil else { return }
        search.inSelection = value == .selection
        switch value {
        case .nearby: search.scope = .nearby
        case .dimension: search.scope = .wholeWorld
        case .selection, .structure: break
        }
    }

    private var detail: String {
        switch area {
        case .nearby: "Search within 8 chunks of the camera."
        case .dimension: "Search saved chunks in this dimension. Stop keeps the results found so far."
        case .structure: "Search throughout this structure. Select a block or region to make In selection available."
        case .selection:
            editing.selection == nil
                ? "Select a block or region, or choose another search area."
                : "Search only inside the selected shape."
        }
    }
}
