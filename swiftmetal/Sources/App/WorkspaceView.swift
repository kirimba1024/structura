import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var session: EditorSession
    var body: some View {
        VStack(spacing: 0) {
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
                if let source = session.editing?.structure {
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
                Menu("Resources") {
                    Toggle("Fullbright",isOn: $session.fullbright)
                    Button("Add resource pack…") { session.chooseResourcePack() }
                    ForEach(session.resourcePacks,id: \.path) { pack in Text(pack.lastPathComponent) }
                    Button("Use vanilla resources") { session.clearResourcePacks() }.disabled(session.resourcePacks.isEmpty)
                }.fixedSize()
                if !session.legacyDrafts.isEmpty {
                    Menu("Recover") {
                        ForEach(session.legacyDrafts) { item in Button(item.name) { session.recoverDraft(item) } }
                    }.fixedSize()
                }
                Text(session.title).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(session.lookMode ? "Look · Tab for cursor" : "Cursor · Tab to look")
            }.padding(8).background(Color(red: 0.94,green: 0.93,blue: 0.84))
            ZStack(alignment: .topLeading) {
                ViewportHost(session: session)
                if session.editing == nil && session.renderer == nil && session.progress == 0 {
                    VStack(alignment: .leading,spacing: 12) {
                        Text("Your Minecraft worlds").font(.custom("Monocraft",size: 18))
                        Text("Open starts in Minecraft’s saves folder.").fixedSize(horizontal: false,vertical: true)
                        ForEach(Array(session.worldShortcuts.prefix(6))) { world in
                            Button("Open \(world.name)") { session.chooseShortcut(world.url) }
                        }
                        Button("Browse worlds and structures…") { session.chooseWorld() }
                    }.padding(20).frame(maxWidth: 440,alignment: .leading)
                        .background(Color(red: 0.94,green: 0.93,blue: 0.84)).frame(maxWidth: .infinity,maxHeight: .infinity)
                }
                VStack(alignment: .leading,spacing: 4) {
                    VStack(alignment: .leading,spacing: 4) {
                        Text("WASD · E/Q up/down · +/− speed")
                        Text(session.coordinates)
                    }.font(.custom("Monocraft",size: 12)).padding(8)
                        .background(Color(red: 0.94,green: 0.93,blue: 0.84).opacity(0.9)).allowsHitTesting(false)
                    if let editing = session.editing {
                        ScrollView { EditingPanel(editing: editing) }.frame(width: 344).fixedSize(horizontal: true,vertical: false)
                    }
                }.padding(8)
                if session.editing != nil {
                    GeometryReader { geometry in
                        VStack { HStack { Spacer(); MapPanel(session: session,available: geometry.size) }; Spacer() }.padding(8)
                    }
                }
            }
            VStack(alignment: .leading,spacing: 4) {
                Button("Retry terrain") { Task { await session.coordinator?.retry() } }
                ProgressView(value: session.progress).tint(Color(red: 0.26,green: 0.44,blue: 0.32))
                Text(session.status).lineLimit(1)
                if !session.details.isEmpty { Text(session.details).font(.system(size: 11)).lineLimit(1).help(session.details).textSelection(.enabled) }
            }.frame(maxWidth: .infinity,alignment: .leading).padding(8).background(Color(red: 0.94,green: 0.93,blue: 0.84))
        }.font(.custom("Monocraft",size: 13)).foregroundStyle(Color(red: 0.13,green: 0.24,blue: 0.2)).preferredColorScheme(.light)
    }
}
