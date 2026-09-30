import SwiftUI

struct Crosshair: View {
    var body: some View {
        ZStack {
            Rectangle().frame(width: 16,height: 2)
            Rectangle().frame(width: 2,height: 16)
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.7),radius: 0,x: 1,y: 1)
        .frame(maxWidth: .infinity,maxHeight: .infinity)
    }
}

struct WorkspaceView: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ZStack(alignment: .topLeading) {
                ViewportHost(session: session)
                if session.editing == nil && session.renderer == nil && session.progress == 0 { welcome }
                if session.lookMode { Crosshair().allowsHitTesting(false) }
                VStack(alignment: .leading,spacing: 4) {
                    VStack(alignment: .leading,spacing: 4) {
                        Text("WASD · E/Q up/down · +/− speed · M map · F frame")
                        Text(session.coordinates)
                        if !session.hoverLabel.isEmpty { Text(session.hoverLabel) }
                    }.font(Appearance.body).padding(8)
                        .background(Appearance.paper.opacity(0.9)).allowsHitTesting(false)
                    if let editing = session.editing {
                        ActionBar(editing: editing)
                        ScrollView { EditingPanel(editing: editing,session: session) }
                            .frame(width: Appearance.panelWidth).fixedSize(horizontal: true,vertical: false)
                    }
                }.padding(8)
                if let editing = session.editing {
                    GeometryReader { geometry in
                        VStack(alignment: .trailing,spacing: 8) {
                            HStack { Spacer(); MapPanel(session: session,available: geometry.size) }
                            if !session.largeMap { SelectionSides(editing: editing,projections: editing.projections,session: session) }
                            Spacer()
                        }.padding(8)
                    }
                }
            }
            statusBar
        }.font(Appearance.font(13)).foregroundStyle(Appearance.ink).preferredColorScheme(.light)
            .sheet(item: $session.sheet) { sheet in
                switch sheet {
                case .goTo: GoToSheet(session: session)
                case .controls: ControlsSheet()
                case .backups: BackupSheet(session: session)
                case .issues: IssuesSheet(log: session.issues)
                }
            }
    }

    private var toolbar: some View {
        HStack {
            Button("Open…") { session.chooseWorld() }
            if !session.worldShortcuts.isEmpty {
                Menu("Worlds") {
                    ForEach(session.worldShortcuts) { world in
                        Button(world.name) { session.chooseShortcut(world.url) }
                    }
                }.fixedSize()
            }
            if session.editing == nil,let world = session.worldShortcuts.first(where: { $0.name == "A" }) {
                Button("Open A") { session.chooseShortcut(world.url) }
            }
            if session.dimensions.count > 1 {
                Menu(session.dimensions.first { $0.id == session.dimensionID }?.name ?? "Dimension") {
                    ForEach(session.dimensions) { dimension in
                        Button(dimension.name) { session.chooseShortcut(dimension.storage) }.disabled(dimension.id == session.dimensionID)
                    }
                }.fixedSize()
            }
            if let source = session.editing?.structure { structureViews(source) }
            Menu("View") {
                Toggle("Fullbright",isOn: $session.viewOptions.fullbright)
                Toggle("Face shading",isOn: $session.viewOptions.faceShading)
                Toggle("Ambient occlusion",isOn: $session.viewOptions.ambientOcclusion)
                Toggle("Animate textures",isOn: $session.viewOptions.animatedTextures)
                Toggle("Show creatures",isOn: $session.viewOptions.showsCreatures)
                Toggle("Chunk columns",isOn: $session.viewOptions.chunkColumns)
                Toggle("Section grid",isOn: $session.viewOptions.sectionGrid)
                if session.editing?.structure != nil { Toggle("Structure bounds",isOn: $session.showsBounds) }
                if let projections = session.editing?.projections {
                    Toggle("Selection view",isOn: Binding(get: { projections.shown },set: { projections.shown = $0 }))
                }
                Divider()
                Picker("Detail distance",selection: Binding(get: { session.detailRadius },set: { session.setDistance(detail: $0) })) {
                    ForEach(EditorSession.detailChoices,id: \.self) { Text("\($0) blocks").tag($0) }
                }
                Picker("View distance",selection: Binding(get: { session.viewRadius },set: { session.setDistance(view: $0) })) {
                    ForEach(EditorSession.viewChoices.filter { $0 >= session.detailRadius },id: \.self) { Text("\($0) blocks").tag($0) }
                }
                Divider()
                Button(session.largeMap ? "Close map (M)" : "Open map (M)") { session.toggleMap() }.disabled(session.editing == nil)
                Button("Frame selection (F)") { session.frameSelection() }.disabled(session.editing == nil)
                Button("Go to coordinates…") { session.sheet = .goTo }.disabled(session.editing == nil)
                Divider()
                Button("Controls and keys…") { session.sheet = .controls }
            }.fixedSize()
            Menu("Resources") {
                Text(session.client.map { "Textures: Minecraft "+MinecraftClient.version(of: $0) } ?? "Minecraft textures not found")
                Button("Choose Minecraft client…") { session.chooseClient() }
                Button("Use installed Minecraft") { session.useInstalledClient() }.disabled(session.chosenClient == nil)
                Divider()
                Button("Add resource pack…") { session.chooseResourcePack() }
                ForEach(session.resourcePacks,id: \.path) { pack in Text(pack.lastPathComponent) }
                Button("Use vanilla resources") { session.clearResourcePacks() }.disabled(session.resourcePacks.isEmpty)
            }.fixedSize()
            if !session.legacyDrafts.isEmpty || !session.preservedDrafts.isEmpty {
                Menu("Recover") {
                    if let editing = session.editing {
                        ForEach(session.preservedDrafts) { item in
                            Button("Reapply \(item.actions) edits kept \(item.date.formatted(date: .abbreviated,time: .shortened))") { editing.recoverPreserved(item) }
                        }
                    }
                    if !session.legacyDrafts.isEmpty && !session.preservedDrafts.isEmpty { Divider() }
                    ForEach(session.legacyDrafts) { item in Button(item.name) { session.recoverDraft(item) } }
                }.fixedSize()
            }
            Text(session.title).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(session.lookMode ? "Look · Tab for cursor" : "Cursor · Tab to look")
        }.padding(8).background(Appearance.paper)
    }

    @ViewBuilder private func structureViews(_ source: StructureSource) -> some View {
        if let palettes = source.root["palettes"]?.items,palettes.count > 1 {
            Menu("Palette \(source.paletteIndex+1)") {
                ForEach(palettes.indices,id: \.self) { index in
                    Button("Palette \(index+1)") { session.chooseStructureView(paletteIndex: index) }.disabled(index == source.paletteIndex)
                }
            }
        }
        if let regions = try? LitematicFormat.regions(source.root),regions.count > 1 {
            Menu(source.region ?? "All regions") {
                Button("All regions") { session.chooseStructureView() }
                ForEach(regions,id: \.name) { region in Button(region.name) { session.chooseStructureView(region: region.name) } }
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Your Minecraft worlds").font(Appearance.title)
            Text("Open starts in Minecraft’s saves folder.").fixedSize(horizontal: false,vertical: true)
            ForEach(Array(session.worldShortcuts.prefix(6))) { world in
                Button("Open \(world.name)") { session.chooseShortcut(world.url) }
            }
            Button("Browse worlds and structures…") { session.chooseWorld() }
        }.padding(20).frame(maxWidth: 440,alignment: .leading)
            .background(Appearance.paper).frame(maxWidth: .infinity,maxHeight: .infinity)
    }

    private var statusBar: some View {
        VStack(alignment: .leading,spacing: 4) {
            ProgressView(value: session.progress).tint(Appearance.accent)
            HStack {
                Text(session.status).lineLimit(1)
                if session.terrainErrors > 0 {
                    Button("Retry terrain") { Task { await session.coordinator?.retry() } }
                }
                Spacer()
                IssuesButton(log: session.issues) { session.sheet = .issues }
            }
            if !session.details.isEmpty {
                Text(session.details).font(Appearance.note).lineLimit(1).help(session.details).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity,alignment: .leading).padding(8).background(Appearance.paper)
    }
}

private struct SelectionSides: View {
    @ObservedObject var editing: EditingSession
    @ObservedObject var projections: ProjectionSession
    let session: EditorSession

    var body: some View {
        if editing.selection != nil && projections.shown { ProjectionPanel(projections: projections,session: session) }
    }
}
