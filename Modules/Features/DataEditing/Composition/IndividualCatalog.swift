import Concurrency
import DataEditing
import DataUI
import PixelUI
import Document
import Voxel
import Meshing
import MapsCore
import Assets
import WorldModel
import WorldFiles
import SwiftUI

struct IndividualCatalog: View {
    let session: DocumentSession
    @Bindable var individual: IndividualSession
    @ObservedObject var players: PlayerSession
    @State private var entries: [ResourceGuide.Entry] = []
    @State private var icons: [String: CGImage] = [:]
    @State private var limit = 80
    @State private var total = 0
    @State private var loading = false
    @State private var resultsQuery = ""
    @State private var resultsKind = IndividualKind.block
    @State private var resultsGroup = IndividualEntityGroup.all
    @State private var submitted: String?
    @State private var searchInput = ResourceSearchInput()
    @State private var preview = CatalogPreview()
    @State private var hovered: String?
    @AppStorage("catalog3dPreviews") private var models = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var requestedKind: IndividualKind?
    @State private var requestedGroup: IndividualEntityGroup?
    private struct Request: Hashable {
        let kind: IndividualKind
        let group: IndividualEntityGroup
        let query: String
        let limit: Int
        let materials: Data?
        let models: Bool
    }
    private var matches: [ResourceGuide.Entry] { resultsQuery == individual.search && resultsKind == individual.catalogKind && (individual.catalogKind != .entity || resultsGroup == individual.entityGroup) ? entries : [] }
    private var searchKey: String { individual.catalogKind.rawValue+":"+individual.entityGroup.rawValue+":"+individual.search }

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible(),spacing: 4),GridItem(.flexible(),spacing: 4)],spacing: 4) {
                ForEach(IndividualKind.allCases,id: \.self) { kind in
                    Button(kind.rawValue) { individual.catalogKind = kind; individual.search = ""; limit = 80 }
                        .buttonStyle(PixelButtonStyle(expands: true,selected: individual.catalogKind == kind))
                        .hoverHint(kind.rawValue+"\n"+(kind == .player ? "Browse saved profiles in this world. Choosing a profile opens its existing data; it cannot be placed as a scene object." : "Browse this catalog category. Choosing a resource prepares an independent template; the document stays unchanged until a copy is placed."))
                }
            }
            if individual.catalogKind == .entity {
                PixelPicker(title: "Group",selection: $individual.entityGroup,values: IndividualEntityGroup.allCases)
                    .onChange(of: individual.entityGroup) { _,_ in limit = 80 }
            }
            HStack(spacing: 4) {
                TextField("Name or ID",text: $individual.search).modifier(PixelTextFieldAppearance()).hoverHint("Search by name, ID, description or category")
                .onChange(of: individual.search) { _,_ in limit = 80 }
                .onSubmit {
                    if individual.catalogKind == .player {
                        if let player = matchingPlayers.first { individual.selectPlayer(player.id,in: session) }
                    } else if let entry = matches.first { individual.choose(entry.id,kind: individual.catalogKind,in: session) }
                    else { submitted = searchKey }
                }
                IconActionButton("xmark",title: "Clear search",detail: "Clear the search text and show this category again. The current template and its pending input are kept.",enabled: !individual.search.isEmpty) { _ = searchInput.receive("",typing: false); individual.search = ""; submitted = nil }.frame(width: Appearance.controlHeight)
                Menu {
                    ForEach(individual.recent.prefix(20),id: \.id) { draft in
                        Button(draft.name+" · "+draft.source) { individual.resume(draft,in: session) }
                    }
                } label: { Image(systemName: "clock.arrow.circlepath") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: Appearance.controlHeight,height: Appearance.controlHeight)
                    .disabled(individual.recent.isEmpty).accessibilityLabel("Recent individuals")
                    .hoverHint("Recent individuals\nResume a previous template with its own pending fields and quantity. Opening it does not place or save it.")
            }
            HStack {
                PixelIconToggle("cube.transparent",title: "3D previews",detail: "Show 3D models; hover over one to rotate it.",isOn: $models)
                Spacer(minLength: 0)
            }.font(Appearance.note).frame(height: Appearance.controlHeight)
            ScrollView {
                LazyVStack(alignment: .leading,spacing: 4) {
                    if individual.catalogKind == .player { playerRows }
                    else {
                        LazyVGrid(columns: [GridItem(.flexible(),spacing: 4),GridItem(.flexible(),spacing: 4)],spacing: 4) { ForEach(matches) { entry in
                            Button { individual.choose(entry.id,kind: individual.catalogKind,in: session) } label: {
                                VStack(spacing: 4) {
                                    CatalogThumbnail(image: icons[entry.id],name: entry.name,frames: preview.identifier == entry.id ? preview.frames : []).frame(width: 56,height: 48)
                                    VStack(alignment: .leading,spacing: 2) {
                                        Text(entry.name).font(Appearance.note).lineLimit(2)
                                        Text(entry.id).font(.system(size: 10)).lineLimit(1).foregroundStyle(Appearance.secondaryInk)
                                    }
                                }.padding(4).frame(maxWidth: .infinity,alignment: .leading)
                                    .background(individual.identifier == entry.id && individual.context == nil && individual.draft?.value.kind == individual.catalogKind ? Appearance.highlight : Appearance.paper)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).hoverHint(entry.name+"\nPrepare an independent template for "+entry.id+". The document stays unchanged until a copy is placed."+(entry.description.isEmpty ? "" : "\n"+entry.description)).onHover { hovered = $0 ? entry.id : nil }
                        } }
                        if total > matches.count,!loading {
                            IconActionButton("chevron.down",title: "Show more results",detail: "Show the next 80 matching resources. There are \(total.formatted()) results in this category.") { limit += 80 }.frame(width: Appearance.controlHeight)
                        }
                        if matches.isEmpty,!loading { PanelNote("No matching resources") }
                    }
                }
            }.frame(maxHeight: .infinity)
            if individual.catalogKind != .player {
                IconActionButton("plus.square",title: "Use custom ID",detail: "Create a template for the full ID in the search field, even if it is absent from the catalog. Add required mod fields in NBT; the document changes only when a copy is placed.",enabled: individual.search.contains(":")) { individual.choose(individual.search,kind: individual.catalogKind,in: session) }.frame(width: Appearance.controlHeight)
            }
            Text(loading ? "Searching…" : individual.catalogKind == .player ? "Saved profiles in this world" : "\(total.formatted()) resources · offline catalog").font(Appearance.note)
        }.padding(8).frame(maxWidth: .infinity,maxHeight: .infinity)
            .disabled(session.editing?.busy == true || session.editing?.fileBusy == true || session.editing?.preview != nil)
            .task(id: Request(kind: individual.catalogKind,group: individual.entityGroup,query: individual.search,limit: limit,materials: session.editing?.exportMaterials?.fingerprint,models: models)) { await search() }
            .task(id: models ? hovered : nil) { await preview.load(models ? hovered : nil,kind: individual.catalogKind.resourceKind,materials: session.editing?.exportMaterials,motion: !reduceMotion) }
            .onChange(of: searchKey) { _,_ in hovered = nil }
    }

    private var matchingPlayers: [PlayerReference] {
        players.profiles.filter { individual.search.isEmpty || ($0.name+" "+$0.id).localizedCaseInsensitiveContains(individual.search) }
    }

    private var playerRows: some View {
        LazyVStack(alignment: .leading,spacing: 4) {
            if players.world == nil { PanelNote("Saved players are available in a world. Return to the world to edit a profile.") }
            ForEach(matchingPlayers) { player in
                Button { individual.selectPlayer(player.id,in: session) } label: {
                    VStack(alignment: .leading,spacing: 2) {
                        Text(player.name).font(Appearance.note)
                        Text(player.id).font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    }.padding(4).frame(maxWidth: .infinity,alignment: .leading)
                        .background(individual.context?.playerID == player.id ? Appearance.highlight : Appearance.paper).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverHint(player.name+"\nOpen this saved profile from "+player.file.lastPathComponent+". Pending input stays with this player; choosing the profile does not write it.")
            }
            if players.world != nil,players.profiles.isEmpty { PanelNote(players.busy ? "Reading saved profiles…" : "No saved player profiles.") }
            if players.world != nil,!players.profiles.isEmpty,matchingPlayers.isEmpty { PanelNote("No matching players. Clear the search to see saved profiles.") }
            ForEach(Array(players.readIssues.enumerated()),id: \.offset) { _,issue in PanelNote(issue.description) }
        }
    }

    private func search() async {
        if individual.catalogKind == .player {
            requestedKind = .player; requestedGroup = nil
            _ = searchInput.receive(individual.search,typing: false)
            await players.loadIfNeeded(); return
        }
        guard let worker = session.editing?.files else { return }
        let kind = individual.catalogKind,group = individual.entityGroup,query = individual.search,limit = limit,materials = session.editing?.exportMaterials,models = models
        let debounce = searchInput.receive(query,typing: requestedKind == kind && requestedGroup == group)
        requestedKind = kind; requestedGroup = group
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            if debounce { try await Task.sleep(for: RequestTiming.resourceSearch) }
            let result = try await worker.runCancellable { check in
                let guide = try materials?.guide ?? ResourceGuide.catalog.get()
                let matches = guide.search(query,kind: kind.resourceKind,limit: guide.entries.count)
                    .filter { $0.id != "minecraft:player" && (kind != .entity || $0.id != "minecraft:item" && group.matches($0.id)) }
                let entries = Array(matches.prefix(limit))
                var icons: [String: RasterImage] = [:]
                if let materials {
                    for entry in entries {
                        try check()
                        if let image = try? InventoryItemIcon.catalog(entry.id,kind: kind.resourceKind,materials: materials,models: models) { icons[entry.id] = image }
                    }
                }
                return (entries,matches.count,icons)
            }
            guard !Task.isCancelled,individual.catalogKind == kind,individual.search == query,individual.entityGroup == group,self.models == models else { return }
            entries = result.0; total = result.1
            resultsQuery = query; resultsKind = kind; resultsGroup = group
            icons = result.2.compactMapValues { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
            if submitted == searchKey,let entry = entries.first {
                submitted = nil
                individual.choose(entry.id,kind: kind,in: session)
            }
        } catch is CancellationError {}
        catch { if !Task.isCancelled { individual.message = error.localizedDescription } }
    }
}
