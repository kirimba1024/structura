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
    @FocusState private var queryFocused: Bool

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
            .onChange(of: session.searchFocusRequest, initial: true) { _, _ in
                guard standalone, session.toolWorkspace == .search else { return }
                catalog = nil
                queryFocused = true
            }
            .onChange(of: session.players.dataRevision) { _, _ in search.playerDataChanged() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(session.players.world == nil ? "Name, ID or UUID" : "Name, ID or player UUID", text: $search.text).modifier(
                    PixelTextFieldAppearance()
                ).focused($queryFocused).onSubmit(find)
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
                            : kind == .creatures
                                ? "Toggle creatures, vehicles, decorations and other world entities. Dropped items and saved player profiles have separate categories."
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
        if search.inSelection { return editing.selection.map { "Selection · " + $0.description } ?? "Select an area before searching" }
        if search.kinds == [.players] { return "Saved player profiles" }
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
                if kind == .block, (try? BlockState(identifier: entry.id).isAir) == true { return false }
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
            ListPageControls(ListPage(index: search.page, total: result.matches.count, size: ObjectSearchSession.pageSize), subject: "results") {
                search.turnPage($0 - search.page)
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
                    disabledReason: session.searchGoUnavailable(for: match, editing: editing)
                ) { if let match = search.chosen { go(match) } }
                IconActionButton(
                    CommandIcon.select.symbol, title: "Select result", detail: "Select this object in the active document without changing its data.",
                    disabledReason: match == nil
                        ? "Choose a result first."
                        : search.stale
                            ? "Search again for current results."
                            : match?.playerID != nil
                                ? "Use Properties to open this saved player profile."
                                : editing.busy ? "Wait for the current operation." : editing.preview != nil ? "Apply or cancel the current preview first." : nil
                ) {
                    guard let match = search.chosen else { return }
                    let navigation = session.beginSearchNavigation(editing)
                    Task { _ = await session.selectSearchResult(match, editing: editing, navigation: navigation) }
                }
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
                    if let block = match.block {
                        PositionCoordinates(position: block.vector, integral: true)
                    } else {
                        Text("No saved position").font(Appearance.note)
                    }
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
            .hoverHint(rowNavigationHint(for: match))
            IconActionButton(
                CommandIcon.properties.symbol, title: "Properties",
                detail: "Open \(match.name) in the data editor. An inventory match opens its exact item field.",
                disabledReason: session.searchPropertiesUnavailable(editing: editing)
            ) {
                search.chosen = match
                let navigation = session.beginSearchNavigation(editing)
                Task { await session.openSearchResultProperties(match, editing: editing, navigation: navigation) }
            }.accessibilityLabel("Properties of " + match.name)
        }
    }

    func rowNavigationHint(for match: ObjectMatch) -> String {
        let label = "\(match.name) · \(match.identity)"
        if let reason = session.searchGoUnavailable(for: match, editing: editing) {
            return "\(label)\n\(reason)"
        }
        return "Double-click to go to \(label)"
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
        let navigation = session.beginSearchNavigation(editing, tracksChosenResult: false)
        let entities = search.markedEntities
        let marks = search.marked
        Task {
            @MainActor func currentOrigin() -> Bool {
                navigation.isCurrentOrigin(in: session, editing: editing) && search.marked == marks
            }
            guard await navigation.validate(in: session, editing: editing), currentOrigin() else { return }
            do {
                try await editing.selectEntities(entities, current: currentOrigin)
                guard navigation.isCurrent(in: session, editing: editing), search.marked == marks else { return }
                session.scenePlayer.clear()
                session.entityTransform.reset()
                session.startSelecting()
            } catch is CancellationError {} catch {
                if currentOrigin() { editing.fail(error, "Select marked entities") }
            }
        }
    }

    private func find() {
        search.find(
            selection: editing.selection, cells: editing.selectedCells, center: session.camera.position, playersWorld: session.players.world,
            dimension: session.dimensionID, documentRevision: editing.documentRevision, shape: editing.selectionModel.shape,
            thickness: editing.selectionModel.thickness, profiles: session.players.searchProfiles,
            profileRevision: { [weak players = session.players] in players?.dataRevision ?? 0 })
    }

    private func go(_ match: ObjectMatch) {
        guard session.searchGoUnavailable(for: match, editing: editing) == nil else { return }
        let navigation = session.beginSearchNavigation(editing)
        Task { await session.goToSearchResult(match, editing: editing, navigation: navigation) }
    }
}

@MainActor struct SearchResultNavigation {
    fileprivate let id = UUID()
    private let generation: UInt64
    private let chosenRevision: UInt64?
    private let workspaceRevision: UInt64
    private let inputRevision: UInt64
    private let selectionVersion: UInt64

    fileprivate init(session: DocumentSession, editing: EditingSession, tracksChosenResult: Bool) {
        generation = editing.search.generation
        chosenRevision = tracksChosenResult ? editing.search.chosenRevision : nil
        workspaceRevision = session.workspaceRevision
        inputRevision = session.sceneInputRevision
        selectionVersion = editing.selectionModel.targetVersion
    }

    func isCurrentOrigin(in session: DocumentSession, editing: EditingSession) -> Bool {
        isCurrent(in: session, editing: editing) && editing.selectionModel.targetVersion == selectionVersion
    }

    func isCurrent(in session: DocumentSession, editing: EditingSession) -> Bool {
        session.sceneInputRevision == inputRevision && isCurrentResult(in: session, editing: editing)
    }

    func isCurrentResult(in session: DocumentSession, editing: EditingSession) -> Bool {
        !editing.search.stale && isCurrentRequest(in: session, editing: editing)
    }

    func isCurrentTarget(in session: DocumentSession, editing: EditingSession) -> Bool {
        isCurrentRequest(in: session, editing: editing) && editing.selectionModel.targetVersion == selectionVersion
    }

    private func isCurrentRequest(in session: DocumentSession, editing: EditingSession) -> Bool {
        !Task.isCancelled && session.searchNavigationID == id && session.editing === editing && session.canNavigateWorkspace && session.sheet == nil
            && session.workspaceRevision == workspaceRevision
            && editing.search.generation == generation
            && (chosenRevision == nil || chosenRevision == editing.search.chosenRevision)
            && session.workshop.documentCommandRestriction == nil
            && (session.workshop.activeEditor ?? session.applicationRoot) === session
    }

    func validate(in session: DocumentSession, editing: EditingSession) async -> Bool {
        guard isCurrent(in: session, editing: editing), await editing.search.validate(generation: generation) else { return false }
        return isCurrent(in: session, editing: editing)
    }
}

extension DocumentSession {
    func beginSearchNavigation(_ editing: EditingSession, tracksChosenResult: Bool = true) -> SearchResultNavigation {
        let navigation = SearchResultNavigation(session: self, editing: editing, tracksChosenResult: tracksChosenResult)
        searchNavigationID = navigation.id
        return navigation
    }

    func openSearchResultProperties(_ match: ObjectMatch, editing: EditingSession, navigation: SearchResultNavigation? = nil) async {
        let navigation = navigation ?? beginSearchNavigation(editing)
        guard await navigation.validate(in: self, editing: editing), navigation.isCurrentOrigin(in: self, editing: editing),
            searchPropertiesUnavailable(editing: editing) == nil
        else { return }
        if let playerID = match.playerID {
            guard await loadSearchPlayer(playerID, item: match.item, editing: editing, navigation: navigation) != nil else { return }
            openPlayerDataEditor(focusPath: match.item.map { $0.path + [.key($0.countKey)] }, tab: match.item == nil ? .properties : .fields)
            return
        }
        guard await selectSearchResult(match, editing: editing, navigation: navigation) else { return }
        let path = match.item.map { (match.isCreature ? [.key("Entities"), .index(0)] : []) + $0.path + [.key($0.countKey)] }
        openDataEditor(focusPath: path)
    }

    func searchPropertiesUnavailable(editing: EditingSession) -> String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation." }
        if editing.search.stale { return "Search again for current results." }
        if editing.brushModel.strokeActive { return "Finish or cancel the current stroke first." }
        return editing.preview != nil ? "Apply or cancel the current preview first." : nil
    }

    @discardableResult func chooseSearchTarget(_ choice: CatalogChoice, editing: EditingSession) -> Bool {
        guard self.editing === editing, case .resource(let entry, let kind) = choice else { return false }
        let search = editing.search
        let items = search.kinds.intersection([.items, .inventory])
        let kinds: Set<ObjectSearchKind>
        switch kind {
        case "block":
            guard (try? BlockState(identifier: entry.id).isAir) != true else { return false }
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

    func selectSearchResult(_ match: ObjectMatch, editing: EditingSession, navigation: SearchResultNavigation? = nil) async -> Bool {
        let navigation = navigation ?? beginSearchNavigation(editing)
        guard await navigation.validate(in: self, editing: editing), navigation.isCurrentOrigin(in: self, editing: editing),
            !editing.busy, editing.preview == nil, !editing.brushModel.strokeActive, match.playerID == nil
        else { return false }
        guard let block = match.block else { return false }
        var pickedEntity: WorldEntity?
        @MainActor func current() -> Bool { navigation.isCurrentOrigin(in: self, editing: editing) }
        if let entity = match.entity {
            editing.selectCreature(entity, onSelect: { pickedEntity = $0 }, accepting: current)
        } else if match.isCreature {
            editing.selectCreature(at: block, onSelect: { pickedEntity = $0 }, accepting: current)
        } else {
            editing.choose(block, extending: false)
        }
        await editing.waitForSelection(includingEntityShape: false)
        guard await navigation.validate(in: self, editing: editing) else { return false }
        if match.entity != nil || match.isCreature {
            guard let pickedEntity, editing.isSelected(pickedEntity) else { return false }
        } else {
            guard editing.selectedEntity == nil, editing.selection == BlockSelection(block, block) else { return false }
        }
        return true
    }

    func searchGoUnavailable(for match: ObjectMatch?, editing: EditingSession) -> String? {
        guard let match else { return "Choose a result first." }
        if match.position == nil {
            let nextStep = searchPropertiesUnavailable(editing: editing) ?? "Open Properties to inspect it."
            return "This profile has no valid saved position. " + nextStep
        }
        if editing.search.stale { return "Search again for current results." }
        if editing.preview != nil, match.playerID != nil, let dimension = match.dimension, dimension != dimensionID {
            return "Apply or cancel the current preview before changing dimensions."
        }
        return nil
    }

    func goToSearchResult(_ match: ObjectMatch, editing: EditingSession, navigation: SearchResultNavigation? = nil) async {
        let navigation = navigation ?? beginSearchNavigation(editing)
        guard await navigation.validate(in: self, editing: editing), navigation.isCurrentOrigin(in: self, editing: editing),
            searchGoUnavailable(for: match, editing: editing) == nil, let position = match.position
        else { return }
        guard let playerID = match.playerID else {
            await goToObject(position, entity: match.entity, searchNavigation: navigation)?.value
            return
        }
        guard let player = await loadSearchPlayer(playerID, editing: editing, navigation: navigation),
            player.dimension == dimensionID || editing.preview == nil
        else { return }
        await goToPlayer(player, searchNavigation: navigation, accepting: { navigation.isCurrentTarget(in: self, editing: editing) })?.value
    }

    private func loadSearchPlayer(
        _ playerID: String, item: InventoryMatch? = nil, editing: EditingSession, navigation: SearchResultNavigation
    ) async -> PlayerData? {
        @MainActor func current() -> Bool { navigation.isCurrentOrigin(in: self, editing: editing) }
        @MainActor func validate(_ profile: PlayerData) -> Bool {
            guard let item, !item.matches(in: profile.player) else { return true }
            editing.search.invalidateResults("This player's inventory changed. Run Find again to open the item.")
            return false
        }
        await players.loadIfNeeded()
        guard current(), await players.choose(playerID, validating: validate, accepting: current),
            await navigation.validate(in: self, editing: editing), current(), players.chosen == playerID
        else { return nil }
        return players.selected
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
