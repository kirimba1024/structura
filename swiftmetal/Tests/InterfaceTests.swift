import XCTest
import SwiftUI
import CoreText
@testable import Structura

@MainActor final class InterfaceTests: XCTestCase {
    func testWorldMapRendersAfterOpeningAboveTheTerrain() async throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer { if path == nil { try? FileManager.default.removeItem(at: world) } }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("test-draft"))) { try await store.documentSource($0) }
        let materials = try path == nil ? MaterialLibrary(textures: [],layers: [:]) : MaterialLibrary.load(from: LaunchOptions([]).assetURL())
        let session = EditorSession(options: try LaunchOptions([]))
        session.maps.mode = .slice
        await session.maps.connect(store: store,materials: materials,height: .overworld,document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        let position = path == nil ? SIMD3<Double>(8,124,8) : SIMD3<Double>(-188,124,190)
        session.camera.position = position
        session.maps.update(position: position,sideVisible: true)
        await session.maps.waitUntilIdle()
        _ = try layout(VStack(spacing: 0) {
            MapPanel(session: session)
            ForEach(session.maps.crossSections,id: \.projection) { plane in MapCrossSection(session: session,plane: plane) }
        }.frame(width: 320),name: "three-maps-loaded")
        let editing = EditingSession(document: document) { _ in }
        XCTAssertEqual(try layout(EntityCreationPanel(editing: editing,session: session,expanded: true).frame(width: Appearance.panelWidth-16),name: "add-entity").width,Appearance.panelWidth-16)
        XCTAssertEqual(try layout(EntityCreationPanel(editing: editing,session: session,creation: EntityCreation(kind: .item,identifier: "minecraft:diamond",count: 7),expanded: true).frame(width: Appearance.panelWidth-16),name: "add-dropped-item").width,Appearance.panelWidth-16)
        _ = try layout(WorkspaceOverlays(session: session,editing: editing).frame(width: 1200,height: 704),name: "map-sidebar-loaded")
        let started = Date()
        session.maps.shown = true
        session.maps.update(position: position,sideVisible: false,force: true)
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.mode,.surface)
        XCTAssertFalse(session.maps.isUpdating(.top))
        XCTAssertNotNil(session.maps.contents[.top]?.image)
        XCTAssertTrue(session.maps.contents[.top]?.frame.pixels.contains(where: { $0 != 0 }) == true)
        print("MAP_OPEN visible surface ready: \(Date().timeIntervalSince(started)*1000) ms")
        _ = try layout(MapWorkspace(session: session).frame(width: 1200,height: 680),name: "world-map-loaded")
        session.maps.colorStyle = MapColorStyle(coloring: .height,contours: true)
        session.maps.chunkGrid = true
        await session.maps.waitUntilIdle()
        _ = try layout(MapWorkspace(session: session).frame(width: 680,height: 452),name: "world-map-height")
        session.maps.chooseMode(.cutaway)
        session.maps.setPlane(path == nil ? 4 : 80)
        await session.maps.waitUntilIdle()
        _ = try layout(MapWorkspace(session: session).frame(width: 1200,height: 680),name: "world-map-cutaway")
        session.maps.setBlockFilter(.init(family: .ores))
        session.maps.creatureFamily = .hostile
        await session.maps.waitUntilIdle()
        XCTAssertEqual(try layout(MapWorkspace(session: session,usesMetal: false).frame(width: 680,height: 452),name: "world-map-find-ores"),CGSize(width: 680,height: 452))
        session.maps.selectProjection(.east)
        await session.maps.waitUntilIdle()
        _ = try layout(MapWorkspace(session: session,usesMetal: false).frame(width: 1040,height: 640),name: "world-map-find-east")
        await session.maps.retire().value
    }

    func testPlayerInspectorKeepsInventoryOnSelectAndFieldsFitTheFullEditor() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let data: NBT = .compound(["id":.string("minecraft:player"),"Name":.string("Kiri"),"Pos":.list(type: 6,[.double(4.5),.double(1),.double(4.5)]),
            "Rotation":.list(type: 5,[.float(37),.float(21)]),"Health":.float(20),"SelectedItemSlot":.int(3),"Inventory":.list(type: 10,[])])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,[data])).first)
        let player = PlayerData(id: "local",name: "Kiri",file: fixture.file,world: fixture.root,nested: true,root: data,player: data,digest: Data(),dataVersion: 3955)
        session.scenePlayer.show(player,entity: entity)
        session.scenePlayer.selectDisplayed(editing: editing)
        await editing.projections.waitUntilIdle()
        for tool in [PointerTool.select,.paint,.erase] {
            editing.brushModel.pointerTool = tool
            let size = try layout(WorkspaceInspector(session: session,editing: editing,height: 650),name: "player-inspector-"+tool.rawValue.lowercased())
            XCTAssertEqual(size.width,Appearance.panelWidth)
            XCTAssertEqual(session.scenePlayer.selected?.id,"local")
        }
        editing.brushModel.pointerTool = .select
        let dock = try layout(ActionBar(editing: editing,session: session),name: "player-actions")
        XCTAssertEqual(dock.width,Appearance.panelWidth-16)
        _ = try layout(NBTTreePanel(text: .constant(try SNBT.encode(data)),expanded: true,fillsSpace: true,focusPath: [.key("SelectedItemSlot")],player: true).frame(width: 680,height: 452),name: "player-fields")
        await session.shutdown()
    }

    private func layout<V: View>(_ view: V,name: String) throws -> NSSize {
        if let font = Bundle.main.url(forResource: "Monocraft",withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL,.process,nil) }
        let host = NSHostingView(rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero,size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero,size: size)
        host.layoutSubtreeIfNeeded()
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds,to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name+".png"))
        }
        return size
    }

    func testReferenceAndInventoryHaveReadableLayoutsWithoutReplacingNBT() throws {
        let materials = try MaterialLibrary.load(from: LaunchOptions([]).assetURL())
        let guide = try XCTUnwrap(materials.guide)
        let reference = try layout(ResourceGuidePanel(guide: guide,selected: "minecraft:sculk_sensor"),name: "reference-sculk")
        XCTAssertEqual(reference,CGSize(width: 650,height: 520))
        let nbt = #"{id:"minecraft:chest",Items:[{Slot:0b,id:"minecraft:diamond",count:64},{Slot:8b,id:"minecraft:diamond_sword",count:1,components:{"minecraft:damage":3}}]}"#
        let grid = try layout(InventoryGridPanel(text: .constant(nbt),dataVersion: 3955,materials: materials).frame(width: Appearance.panelWidth-16),name: "inventory-chest")
        XCTAssertEqual(grid.width,Appearance.panelWidth-16)
        XCTAssertGreaterThan(grid.height,170)
        let entry = try XCTUnwrap(guide.entry("minecraft:sculk_sensor"))
        let card = try layout(ResourceGuideCard(entry: entry).frame(width: Appearance.panelWidth-16),name: "reference-card")
        XCTAssertEqual(card.width,Appearance.panelWidth-16)
        XCTAssertGreaterThan(card.height,40)
        let values = NBTFocusValues()
        let host = NSHostingView(rootView: NBTFocusView(values: values))
        host.frame = NSRect(x: 0,y: 0,width: 640,height: 420)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        func fields(_ view: NSView) -> [String] {
            (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(fields)
        }
        XCTAssertTrue(fields(host).contains("7"))
        values.text = #"{Items:[{id:"minecraft:diamond",Count:64b}]}"#
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(fields(host).contains("64"))
        XCTAssertFalse(fields(host).contains("7"))
    }

    func testEditingPanelsFitTheSidePanel() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let editing = EditingSession(document: document) { _ in }
        let chosenView = editing.projections.mode
        defer { editing.projections.mode = chosenView }
        editing.projections.mode = .sides
        let glass = BlockState(name: "minecraft:glass",properties: [:])
        for x in 1...3 { _ = try await document.fill(BlockSelection(BlockPosition(x: x,y: 1,z: 1),BlockPosition(x: x,y: 2,z: 1)),with: glass,id: UUID()) }
        _ = try await document.undo(id: UUID())
        await editing.refreshStatus()
        editing.setCorner(BlockPosition(x: 1,y: 1,z: 1),second: false)
        editing.setCorner(BlockPosition(x: 12,y: 6,z: 9),second: true)
        editing.search.text = "glass"
        editing.search.find(selection: editing.selection,cells: nil,center: SIMD3(8,8,8))
        await editing.search.waitUntilIdle()
        XCTAssertEqual(editing.search.result?.total,4)
        editing.search.chosen = editing.search.rows.first
        let session = EditorSession(options: try LaunchOptions([]))
        editing.brushModel.pointerTool = .paint; editing.brushModel.brushOperation = .raise
        XCTAssertEqual(try layout(PointerTools(editing: editing).frame(width: Appearance.panelWidth-16),name: "terrain-brush" ).width,Appearance.panelWidth-16)
        editing.brushModel.brushOperation = .level
        XCTAssertEqual(try layout(PointerTools(editing: editing).frame(width: Appearance.panelWidth-16),name: "terrain-level" ).width,Appearance.panelWidth-16)
        editing.brushModel.brushOperation = .smooth; editing.brushModel.moveWithTerrain = true
        XCTAssertEqual(try layout(PointerTools(editing: editing).frame(width: Appearance.panelWidth-16),name: "terrain-smooth" ).width,Appearance.panelWidth-16)
        editing.brushModel.pointerTool = .select; editing.brushModel.brushOperation = .paint
        XCTAssertEqual(try layout(WorkspaceView(session: session).frame(width: 680,height: 452),name: "whole-window-680"),CGSize(width: 680,height: 452))
        for section in [ToolSection.blocks,.objects,.history,.files] {
            let tab = section.rawValue
            let size = try layout(EditingPanel(editing: editing,session: session,section: section).frame(width: Appearance.panelWidth),name: "tools-"+tab.lowercased())
            XCTAssertEqual(size.width,Appearance.panelWidth,tab)
        }

        for section in ToolSection.allCases {
            XCTAssertEqual(try layout(ToolWorkspace(session: session,editing: editing,section: section).frame(width: 1040,height: 640),name: "tools-workspace-"+section.rawValue.lowercased()),CGSize(width: 1040,height: 640))
        }

        XCTAssertEqual(try layout(WorkspaceDock(session: session,editing: editing).frame(width: 680),name: "bottom-dock-680"),CGSize(width: 680,height: Appearance.dockHeight))
        for size in [CGSize(width: 1040,height: 340),CGSize(width: 1512,height: 850)] {
            let suffix = String(Int(size.width))
            let empty = try layout(WorkspaceOverlays(session: session,editing: editing).frame(width: size.width,height: size.height),name: "workspace-"+suffix)
            XCTAssertEqual(empty,size)
            XCTAssertEqual(try layout(WorkspaceOverlays(session: session,editing: editing).frame(width: size.width,height: size.height),name: "workspace-tools-"+suffix),size)
            session.maps.shown = true
            XCTAssertEqual(try layout(MapWorkspace(session: session).frame(width: size.width,height: size.height),name: "map-grid-"+suffix),size)
            session.maps.focus(.north)
            XCTAssertEqual(try layout(MapWorkspace(session: session).frame(width: size.width,height: size.height),name: "map-focused-"+suffix),size)
            session.maps.focus(nil)
            session.maps.shown = false
        }
        for width in [680.0,1200.0] {
            XCTAssertEqual(try layout(LoadingStatusBar(session: session).frame(width: width),name: "loading-\(Int(width))"),CGSize(width: width,height: Appearance.statusHeight))
            XCTAssertGreaterThan(try layout(ExitSheet(session: session).frame(width: width),name: "exit-\(Int(width))").height,100)
            _ = try layout(LoadingProgressCell(title: "Loading terrain 1900 / 3357",value: 0.56,elapsed: "1m 11s",remaining: "56s")
                .frame(width: width-260).padding(2).background(Appearance.paper),name: "loading-progress-\(Int(width))")
        }

        for (name,size) in [
            ("editing-panel",try layout(EditingPanel(editing: editing,session: session).frame(width: Appearance.panelWidth),name: "editing-panel")),
            ("action-bar",try layout(ActionBar(editing: editing),name: "action-bar")),
            ("history",try layout(HistoryPanel(editing: editing,expanded: true).frame(width: Appearance.panelWidth-16),name: "history")),
            ("find",try layout(ObjectSearchPanel(search: editing.search,editing: editing,session: session,expanded: true).frame(width: Appearance.panelWidth-16),name: "find"))
        ] {
            XCTAssertLessThanOrEqual(size.width,Appearance.panelWidth,name)
            XCTAssertGreaterThan(size.height,40,name)
        }
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.images.count,6)
        let sides = try layout(ProjectionPanel(projections: editing.projections,session: session),name: "six-sides")
        XCTAssertEqual(sides.width,ProjectionPanel.width); XCTAssertGreaterThan(sides.height,120)
        editing.propose(erase: false)
        let preview = try layout(ActionBar(editing: editing),name: "action-bar-preview")
        XCTAssertLessThanOrEqual(preview.width,Appearance.panelWidth)
        XCTAssertEqual(preview.height,Appearance.actionHeight)
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [glass],indices: [0,0],objects: [])
        editing.acceptProposal(.placement(PlacementPlan(clipboard: clipboard,origin: BlockPosition(x: 1,y: 4,z: 1))))
        editing.setPlacement(creatures: false)
        XCTAssertEqual(editing.preview?.placement?.creatures,false)
        let placement = try layout(ActionBar(editing: editing),name: "action-bar-placement")
        XCTAssertLessThanOrEqual(placement.width,Appearance.panelWidth)
        XCTAssertEqual(placement.height,Appearance.actionHeight)
        editing.statusModel.fileMessage = String(repeating: "A long error must remain readable without moving the buttons. ",count: 12)
        XCTAssertEqual(try layout(ActionBar(editing: editing),name: "action-bar-error"),placement)
        editing.setPlacement(blocks: false)
        XCTAssertEqual(editing.preview?.placement?.blocks,true,"At least one of blocks or creatures stays on")
        editing.setPlacement(creatures: true)
        editing.cancel()
        session.issues.report("Unable to open A: The world changed while it was read")
        session.issues.report("Save failed: Disk full")
        XCTAssertEqual(try layout(IssuesSheet(log: session.issues),name: "issues").width,560)
        editing.projections.mode = .model
        XCTAssertEqual(try layout(ProjectionPanel(projections: editing.projections,session: session),name: "selection-3d").width,ProjectionPanel.width)
        let tree = try layout(NBTTreePanel(text: .constant(#"{id:"minecraft:chest",Items:[{Slot:0b,id:"minecraft:diamond",count:64}],CustomName:"Loot"}"#),expanded: true)
            .frame(width: Appearance.panelWidth-16),name: "nbt-tree")
        XCTAssertLessThanOrEqual(tree.width,Appearance.panelWidth)
        let goTo = try layout(GoToSheet(session: session),name: "go-to"),controls = try layout(ControlsSheet(),name: "controls")
        XCTAssertEqual(goTo.width,400); XCTAssertEqual(controls.width,560)
        XCTAssertEqual(try layout(BackupSheet(session: session),name: "backups").width,520)
        XCTAssertGreaterThan(controls.height,300)
    }
}

@MainActor private final class NBTFocusValues: ObservableObject {
    @Published var text = #"{Items:[{id:"minecraft:diamond",Count:7b}]}"#
}

private struct NBTFocusView: View {
    @ObservedObject var values: NBTFocusValues
    var body: some View {
        NBTTreePanel(text: $values.text,expanded: true,fillsSpace: true,focusPath: [.key("Items"),.index(0),.key("Count")])
    }
}
