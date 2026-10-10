import XCTest
import Metal
import AppKit
@testable import Structura

enum EditorSessionImages {
    @MainActor static func png(_ icon: EntityIcon) -> Data? {
        guard let image = PixelImage.rgba(Data(icon.pixels),width: icon.width,height: icon.height) else { return nil }
        let scaled = NSImage(size: NSSize(width: icon.width*8,height: icon.height*8))
        scaled.lockFocus(); NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: image,size: NSSize(width: icon.width,height: icon.height)).draw(in: NSRect(x: 0,y: 0,width: icon.width*8,height: icon.height*8))
        scaled.unlockFocus()
        return scaled.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png,properties: [:]) }
    }
}

final class WorkbenchParityTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])

    private func creature(_ id: String,at p: SIMD3<Double>,extra: [String: NBT] = [:]) -> NBT {
        .compound(["id":.string("minecraft:"+id),"UUID":.ints([1,2,3,Int32.random(in: 4...100000)]),"Pos":.list(type: 6,[.double(p.x),.double(p.y),.double(p.z)]),
                   "Rotation":.list(type: 5,[.float(0),.float(0)])].merging(extra) { _,new in new })
    }

    private func column(_ fill: (Int) -> BlockState,entities: [NBT] = []) throws -> ChunkColumn {
        var palette: [BlockState] = [],lookup: [BlockState: UInt16] = [:]
        let indices = (0..<4096).map { i -> UInt16 in
            let state = fill(i)
            if let id = lookup[state] { return id }
            let id = UInt16(palette.count); palette.append(state); lookup[state] = id; return id
        }
        return ChunkColumn(address: ColumnAddress(x: 0,z: 0),dataVersion: 3955,sections: [0: SectionPage(y: 0,palette: palette,indices: indices)],
                           sourceBytes: 0,fingerprint: 0,entities: try WorldEntity.read(.list(type: 10,entities)))
    }

    func testPointerChoosesACreatureInFrontOfTheBlockBehindIt() async throws {
        let wall = try column({ i in (i & 15) == 8 ? self.stone : BlockState.air },entities: [creature("zombie",at: SIMD3(4.5,2,4.5))])
        let ray = BlockRay(origin: SIMD3(0.5,3,4.5),direction: SIMD3(1,0,0))
        guard case .entity(let entity)? = try await ray.target(read: { _ in wall }) else { return XCTFail("The zombie in front of the wall is the target") }
        XCTAssertEqual(entity.id,"minecraft:zombie")
        let past = BlockRay(origin: SIMD3(0.5,3,10.5),direction: SIMD3(1,0,0))
        guard case .block(let hit)? = try await past.target(read: { _ in wall }) else { return XCTFail("Without a creature the wall is the target") }
        XCTAssertEqual(hit.position,BlockPosition(x: 8,y: 3,z: 10))
        var clipped = ray; clipped.visible = { $0.x < 3 }
        let hidden = try await clipped.target(read: { _ in wall })
        XCTAssertNil(hidden.flatMap { if case .entity = $0 { return $0 } else { return nil } },"A creature beyond the clip plane is not picked")
        let baby = try WorldEntity.read(.list(type: 10,[creature("zombie",at: .zero,extra: ["IsBaby":.byte(1)])]))[0]
        let box = try XCTUnwrap(EntityBounds.box(baby))
        XCTAssertEqual(box.upper.y-box.lower.y,0.975,accuracy: 1e-9)
        XCTAssertNil(EntityBounds.box(try WorldEntity.read(.list(type: 10,[creature("marker",at: .zero)]))[0]))
    }

    func testGuideLinesCoverChunkCornersAndSectionRows() {
        let columns = GuideLines(chunks: true,sections: false,height: -64...319).vertices(camera: SIMD3(8,70,8))
        XCTAssertEqual(columns.count,(GuideLines.reach*2+2)*(GuideLines.reach*2+2)*2)
        XCTAssertTrue(columns.allSatisfy { $0.w == 0 })
        let grid = GuideLines(chunks: false,sections: true,height: -64...319).vertices(camera: SIMD3(8,70,8))
        XCTAssertGreaterThan(grid.count,columns.count)
        XCTAssertTrue(grid.contains { $0.w == 1 && abs($0.y-(64-70)) < 0.001 })
        XCTAssertTrue(GuideLines(chunks: false,sections: false,height: 0...15).vertices(camera: .zero).isEmpty)
    }

    func testPlacementCanLeaveBlocksOrCreaturesBehind() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft")),persistence: DocumentPersistence.world(world)) { try await store.documentSource($0) }
        try await document.restore()
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(1,2,1),palette: [glass],indices: [0,0],objects: [],entities: [creature("pig",at: SIMD3(0.5,0,0.5))])
        var placement = PlacementPlan(clipboard: clipboard,origin: BlockPosition(x: 2,y: 2,z: 2),creatures: false)
        XCTAssertTrue(EditProposal.placement(placement).isPlacement)
        _ = try await document.edit(EditProposal.placement(placement).validatedEdits(),label: placement.label,id: UUID())
        var placed = try await document.column(ColumnAddress(x: 0,z: 0))
        XCTAssertEqual(placed?.sections[0]?.state(2,2,2),glass)
        XCTAssertEqual(placed?.entities.count,0)
        placement.origin = BlockPosition(x: 4,y: 2,z: 2); placement.creatures = true; placement.blocks = false
        _ = try await document.edit(EditProposal.placement(placement).validatedEdits(),label: placement.label,id: UUID())
        placed = try await document.column(ColumnAddress(x: 0,z: 0))
        XCTAssertEqual(placed?.sections[0]?.state(4,2,2),stone)
        XCTAssertEqual(placed?.entities.map(\.id),["minecraft:pig"])
        let moved = EditProposal.placement(PlacementPlan(clipboard: clipboard,origin: BlockPosition(x: 6,y: 2,z: 2),
            source: SelectionRequest(selection: clipboard.selection(at: BlockPosition(x: 4,y: 2,z: 2))),blocks: true,creatures: false))
        let edits = try moved.validatedEdits()
        XCTAssertEqual(edits.first?.removeEntities,false,"Leaving creatures behind keeps them at the source")
        XCTAssertNil(edits.last?.clipboard?.entities)
    }

    func testThicknessInteriorAboveSurfaceAndExposedCells() throws {
        let box = BlockSelection(BlockPosition.zero,BlockPosition(x: 5,y: 5,z: 5))
        let inner = BlockPosition(x: 2,y: 2,z: 2),edge = BlockPosition(x: 1,y: 3,z: 3)
        XCTAssertTrue(SelectionShape.interior.contains(inner,in: box,thickness: 2))
        XCTAssertFalse(SelectionShape.interior.contains(edge,in: box,thickness: 2))
        XCTAssertTrue(SelectionShape.shell.contains(edge,in: box,thickness: 2))
        XCTAssertFalse(SelectionShape.shell.contains(edge,in: box))
        XCTAssertTrue(SelectionShape.floor.contains(BlockPosition(x: 3,y: 1,z: 3),in: box,thickness: 2))
        let hill = BlockClipboard(dataVersion: 3955,size: SIMD3(2,3,1),palette: [BlockState.air,stone],indices: [1,1,1,0,0,0],objects: [])
        let area = hill.selection(at: BlockPosition(x: 10,y: 0,z: 0))
        XCTAssertEqual(try hill.surfaceCells(in: area,above: true),[BlockPosition(x: 10,y: 2,z: 0),BlockPosition(x: 11,y: 1,z: 0)])
        XCTAssertEqual(try hill.surfaceCells(in: area),[BlockPosition(x: 10,y: 1,z: 0),BlockPosition(x: 11,y: 0,z: 0)])
        let solid = BlockClipboard(dataVersion: 3955,size: SIMD3(3,3,3),palette: [stone],indices: [UInt32](repeating: 0,count: 27),objects: [])
        let core = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 1,y: 1,z: 1))
        XCTAssertTrue(try solid.exposedCells(in: core,margin: SIMD3(1,1,1)).isEmpty,"A block surrounded by stone is not exposed")
        XCTAssertEqual(try hill.exposedCells(in: area,margin: .zero).count,2)
    }

    @MainActor func testMobHeadIconsKeepTheirSilhouetteAndStayMarkerSized() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        guard FileManager.default.fileExists(atPath: jar.path) else { throw XCTSkip("Minecraft 1.21.1 resources are not installed") }
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        for id in ["zombie","pig","creeper","horse","squid","bat","player","sheep"] {
            let entity = try WorldEntity.read(.list(type: 10,[creature(id,at: .zero)]))[0]
            let icon = try XCTUnwrap(EntityIcons.icon(entity,models: models),id)
            XCTAssertLessThanOrEqual(max(icon.width,icon.height),30,id)
            XCTAssertGreaterThanOrEqual(min(icon.width,icon.height),6,id)
            XCTAssertEqual(icon.pixels.count,icon.width*icon.height*4)
            XCTAssertTrue(stride(from: 3,to: icon.pixels.count,by: 4).contains { icon.pixels[$0] == 0 },"\(id) keeps a transparent exterior")
            XCTAssertNotNil(EntityIcons.key(entity,models: models))
        }
        let boat = try WorldEntity.read(.list(type: 10,[creature("boat",at: .zero)]))[0]
        XCTAssertNil(EntityIcons.icon(boat,models: models))
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            for id in ["zombie","pig","creeper","horse","squid","bat","player","sheep","cat","wolf","villager","chicken","cow","skeleton","spider","parrot"] {
                let entity = try WorldEntity.read(.list(type: 10,[creature(id,at: .zero)]))[0]
                guard let icon = EntityIcons.icon(entity,models: models),let image = EditorSessionImages.png(icon) else { continue }
                try image.write(to: URL(fileURLWithPath: directory).appendingPathComponent("icon-\(id).png"))
            }
        }
    }

    func testSelectionModelRendersOffscreenWithTextures() async throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        guard FileManager.default.fileExists(atPath: jar.path),let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal or Minecraft 1.21.1 resources are unavailable") }
        let materials = try TestResources.java1211Materials()
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(3,3,3),palette: [stone,glass],indices: (0..<27).map { $0 == 13 ? 1 : 0 },objects: [])
        let model = try SelectionModel.build(clipboard,materials: materials)
        XCTAssertGreaterThan(model.faces,0)
        XCTAssertEqual(model.center,SIMD3(1.5,1.5,1.5))
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        try await renderer.setModel(model,revision: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 64,height: 64,mipmapped: false)
        descriptor.usage = [.renderTarget,.shaderRead]; descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let frame = ModelFrame(texture: texture,eye: ModelOrbit().eye(center: model.center,radius: model.radius,aspect: 1),center: model.center,aspect: 1)
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
            Task { await renderer.drawModel(frame) { done.resume() } }
        }
        var pixels = [UInt8](repeating: 0,count: 64*64*4)
        texture.getBytes(&pixels,bytesPerRow: 64*4,from: MTLRegionMake2D(0,0,64,64),mipmapLevel: 0)
        let sky = Array(pixels[0..<4])
        let center = Array(pixels[(32*64+32)*4..<(32*64+32)*4+4])
        XCTAssertNotEqual(center,sky,"The stone model covers the middle of the view")
        let covered = stride(from: 0,to: pixels.count,by: 4).filter { Array(pixels[$0..<$0+4]) != sky }.count
        XCTAssertGreaterThan(covered,400); XCTAssertLessThan(covered,64*64)
        await renderer.finish()
    }

    @MainActor func testIssuesKeepTheLatestUniqueDetails() {
        let log = IssueLog(directory: nil)
        log.report("  First problem \n"); log.report("Second problem"); log.report("First problem")
        XCTAssertEqual(log.issues.map(\.text),["Second problem","First problem"])
        for i in 0..<40 { log.report("Problem \(i)") }
        XCTAssertEqual(log.issues.count,IssueLog.capacity)
        XCTAssertTrue(log.details.contains("Problem 39"))
        log.clear()
        XCTAssertTrue(log.issues.isEmpty)
    }

    func testActionJournalRotatesAtItsLimit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-journal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = ActionJournal(directory: directory)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        try Data(repeating: 120,count: ActionJournal.limit-32).write(to: journal.file)
        for i in 0..<5 { journal.write(["kind": "action","label": "Fill \(i)"]) }
        await journal.waitUntilIdle()
        let current = try Data(contentsOf: journal.file)
        XCTAssertLessThanOrEqual(current.count,ActionJournal.limit)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("actions.1.jsonl").path))
        let line = try XCTUnwrap(String(data: current,encoding: .utf8)?.split(separator: "\n").last)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String])?["label"],"Fill 4")
    }

    func testOlderDraftWithABaselineRecoversOnlyItsChangedCells() throws {
        let dirt = BlockState(name: "minecraft:dirt",properties: [:])
        let draft = SectionPage(y: 0,palette: [stone,glass],indices: (0..<4096).map { $0 == 5 ? 1 : 0 })
        let address = ColumnAddress(x: 1,z: 0),p = BlockPosition(x: 21,y: 0,z: 0)
        let original = ChunkColumn(address: address,dataVersion: 3955,
            sections: [0:SectionPage(y: 0,palette: [stone],indices: [UInt16](repeating: 0,count: 4096))],sourceBytes: 0,fingerprint: 0)
        let current = ChunkColumn(address: address,dataVersion: 3955,
            sections: [0:SectionPage(y: 0,palette: [dirt,stone],indices: (0..<4096).map { $0 == 5 ? 1 : 0 })],sourceBytes: 0,fingerprint: 0)
        let change = PageChange(address: PageAddress(column: address,y: 0),before: nil,after: PagePatch(page: draft,removedObjects: []))
        let command = DocumentCommand(label: "Fill",selection: BlockSelection(p,p),changedBlocks: 1,pages: [change])
        let archive = DocumentArchive(world: "/test",sources: [address:Data([1])],commands: [command],cursor: 1,baselines: [address:original])
        let recovery = try DraftRecovery(archive,world: "/test",bounds: nil),edit = try XCTUnwrap(recovery.edit(over: current))
        try RecoveryValidation.check(edit,in: current)
        let changes = try EditPreparation.column(current,view: DocumentView(),edits: [edit],placements: [[]])
        var view = DocumentView(); try view.apply(changes.pages,forward: true)
        XCTAssertEqual(view.column(current).sections[0]?.state(5,0,0),glass)
        XCTAssertEqual(view.column(current).sections[0]?.state(6,0,0),dirt)
        XCTAssertEqual(changes.count,1)
    }
}
