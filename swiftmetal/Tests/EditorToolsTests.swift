import XCTest
@testable import Structura

final class EditorToolsTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let dirt = BlockState(name: "minecraft:dirt",properties: [:])

    func testTransformsRoundTripCellsPropertiesAndBlockEntities() throws {
        let stair = BlockState(name: "minecraft:oak_stairs",properties: ["facing":"north","half":"bottom","shape":"inner_left"])
        let chest = BlockState(name: "minecraft:chest",properties: ["facing":"west","type":"left"])
        let sign = BlockState(name: "minecraft:oak_sign",properties: ["rotation":"3"])
        let rail = BlockState(name: "minecraft:rail",properties: ["shape":"north_east"])
        let object = BlockEntity(position: BlockPosition(x: 1,y: 0,z: 0),data: .compound(["id":.string("minecraft:chest"),"Items":.list(type: 10,[])]))
        let source = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,3),palette: [stair,chest,sign,rail,stone],indices: [0,1,2,3,4,BlockClipboard.omitted],objects: [object])
        let turn = BlockTransform(axis: .y,mirror: false)
        var result = source
        for _ in 0..<4 { result = try result.transformed(turn) }
        XCTAssertEqual(result.size,source.size); XCTAssertEqual(result.indices,source.indices)
        XCTAssertEqual(result.palette,source.palette); XCTAssertEqual(result.objects.first?.position,object.position)
        XCTAssertEqual(result.objects.first?.data["Items"],object.data["Items"])
        let mirrored = try source.transformed(BlockTransform(axis: .x,mirror: true))
        XCTAssertEqual(mirrored.palette[0].properties["shape"],"inner_right")
        XCTAssertEqual(mirrored.palette[1].properties["type"],"right")
        XCTAssertEqual(mirrored.palette[2].properties["rotation"],"13")
        let restored = try mirrored.transformed(BlockTransform(axis: .x,mirror: true))
        XCTAssertEqual(restored.palette,source.palette); XCTAssertEqual(restored.indices,source.indices)
        XCTAssertThrowsError(try source.transformed(BlockTransform(axis: .x,mirror: false)))
        let log = BlockState(name: "minecraft:oak_log",properties: ["axis":"y"])
        XCTAssertEqual(try BlockTransform(axis: .x,mirror: false).state(log).properties["axis"],"z")
        let turned = try source.transformed(turn)
        XCTAssertEqual(turned.state(BlockPosition(x: 2,y: 0,z: 0))?.properties["facing"],"east")
    }

    func testConditionsAndWeightedPatternsHaveStableWorldCoordinates() throws {
        let p = BlockPosition(x: -17,y: 7,z: 20)
        let rule = try BlockExpression.predicate("stone & y=0..10 | @axis=y & !air")
        XCTAssertTrue(rule.matches(stone,at: p,object: nil))
        XCTAssertFalse(rule.matches(dirt,at: p,object: nil))
        XCTAssertFalse(BlockPredicate.solid.matches(.omitted,at: p,object: nil))
        let mix = try XCTUnwrap(BlockExpression.pattern("3*stone; 1*dirt",seed: 17,gradient: nil))
        let a = BlockSelection(BlockPosition(x: -32,y: 0,z: 0),BlockPosition(x: 31,y: 15,z: 31))
        let b = BlockSelection(p,BlockPosition(x: -1,y: 9,z: 31))
        XCTAssertEqual(mix.state(at: p,in: a),mix.state(at: p,in: b))
        let gradient = try XCTUnwrap(BlockExpression.pattern("stone; dirt",seed: 17,gradient: .y))
        XCTAssertEqual(gradient.state(at: a.lower,in: a),stone)
        XCTAssertEqual(gradient.state(at: a.upper,in: a),dirt)
        XCTAssertThrowsError(try BlockExpression.pattern("0*stone",seed: 0,gradient: nil))
    }

    func testConnectedSelectionAndShapesOperateOnExactCells() throws {
        let origin = BlockPosition(x: -16,y: 0,z: -16)
        let box = BlockSelection(origin,BlockPosition(x: -14,y: 2,z: -14))
        var indices = [UInt32](repeating: 1,count: 27)
        for i in [0,1,4,13,26] { indices[i] = 0 }
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(3,3,3),palette: [stone,BlockState.air],indices: indices,objects: [])
        let connected = try value.connected(from: origin,in: box,plane: nil)
        let planar = try value.connected(from: origin,in: box,plane: .y)
        XCTAssertEqual(connected.count,4); XCTAssertEqual(planar.count,3)
        let filtered = try value.filtered(in: box,shape: .box,cells: connected)
        XCTAssertEqual(filtered.indices.filter { $0 != BlockClipboard.omitted }.count,4)
        let all = (0..<27).map { BlockPosition(x: origin.x+$0%3,y: $0/9,z: origin.z+$0/3%3) }
        XCTAssertEqual(all.filter { SelectionShape.walls.contains($0,in: box) }.count,24)
        XCTAssertEqual(all.filter { SelectionShape.frame.contains($0,in: box) }.count,20)
        XCTAssertEqual(all.filter { SelectionShape.floor.contains($0,in: box) }.count,9)
    }

    func testRepeatDestinationFilterAndUndoAreOneAtomicCommand() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [dirt,BlockState.air],indices: [0,1],objects: [])
        let start = BlockPosition(x: 1,y: 1,z: 1)
        var placement = PlacementPlan(clipboard: value,origin: start,predicate: .name("minecraft:stone"),includeAir: false,repeatCount: 4,step: SIMD3(3,0,0))
        let preview = EditProposal.placement(placement)
        XCTAssertEqual(preview.extent.upper.x,11)
        let result = try await document.edit(preview.validatedEdits(),label: preview.label,id: UUID())
        XCTAssertEqual(result.changedBlocks,4)
        let column = try await document.column(ColumnAddress(x: 0,z: 0))
        for x in [1,4,7,10] {
            XCTAssertEqual(column?.sections[0]?.state(x,1,1),dirt)
            XCTAssertEqual(column?.sections[0]?.state(x+1,1,1),stone)
        }
        _ = try await document.undo(id: UUID())
        let undone = await document.snapshot(); XCTAssertTrue(undone.pages.isEmpty)
        placement.repeatCount = 8
        do { _ = try await document.edit(EditProposal.placement(placement).validatedEdits(),label: "Repeat",id: UUID()); XCTFail("Unknown columns accepted") } catch {}
        let after = await document.snapshot(); XCTAssertTrue(after.pages.isEmpty)
        let status = await document.status(); XCTAssertTrue(status.canRedo)
    }

    func testSparseStructureDocumentEditUndoSaveReopenAndMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("source.nbt"),output = folder.appendingPathComponent("edited.nbt")
        let value = BlockClipboard(dataVersion: 3105,size: SIMD3(3,2,2),palette: [stone,BlockState.air],indices: [0,BlockClipboard.omitted,1,0,0,0,0,0,0,0,0,0],objects: [])
        guard case .compound(var root) = try StructureFormat.root(value,spongeVersion: nil) else { return XCTFail("Root") }
        root["Custom"] = .long(42)
        try Deflater.encode(NBTWriter.encode(.compound(root)),gzip: true).write(to: file)
        let original = try Data(contentsOf: file), source = try StructureSource(file: file)
        let store = WorldStore(world: file,structure: source)
        let document = WorldDocument(world: file,draft: DocumentDraft(world: file,directory: folder.appendingPathComponent("draft")),bounds: source.bounds) { try await store.documentSource($0) }
        try await document.restore()
        let omitted = BlockPosition(x: 1,y: 0,z: 0),region = BlockSelection(omitted,omitted)
        let first = try await document.copy(source.bounds,id: UUID())
        XCTAssertNil(first.state(omitted)); XCTAssertTrue(first.state(BlockPosition(x: 2,y: 0,z: 0))!.isAir)
        _ = try await document.fill(region,with: dirt,id: UUID())
        _ = try await document.undo(id: UUID())
        let restored = try await document.copy(source.bounds,id: UUID()); XCTAssertNil(restored.state(omitted))
        _ = try await document.redo(id: UUID())
        let accepted = try await document.copy(source.bounds,id: UUID())
        try source.saveCopy(accepted,to: output)
        let reopened = try StructureSource(file: output)
        XCTAssertEqual(reopened.clipboard.dataVersion,3105); XCTAssertEqual(reopened.root["Custom"],.long(42))
        XCTAssertEqual(reopened.clipboard.state(omitted),dirt)
        XCTAssertEqual(try Data(contentsOf: file),original)
        let reopenedDocument = WorldDocument(world: file,draft: DocumentDraft(world: file,directory: folder.appendingPathComponent("draft")),bounds: source.bounds) { try await store.documentSource($0) }
        try await reopenedDocument.restore()
        let recovered = try await reopenedDocument.copy(source.bounds,id: UUID()); XCTAssertEqual(recovered.state(omitted),dirt)
        do { _ = try await document.fill(BlockSelection(BlockPosition(x: 5,y: 0,z: 0),BlockPosition(x: 5,y: 0,z: 0)),with: dirt,id: UUID()); XCTFail("Bounds ignored") } catch {}
        try Data([0]).write(to: file)
        XCTAssertThrowsError(try source.saveCopy(accepted,to: output))
        XCTAssertEqual(try StructureSource(file: output).clipboard.state(omitted),dirt)
    }

    func testSpongeDocumentSavePreservesVersionOffsetAndMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for version in [2,3] {
            let input = folder.appendingPathComponent("source-\(version).schem"),output = folder.appendingPathComponent("edited-\(version).schem")
            let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,1),palette: [stone],indices: [0,0],objects: [])
            let generated = try StructureFormat.root(value,spongeVersion: version)
            guard case .compound(var fields) = generated["Schematic"] ?? generated else { return XCTFail("Root") }
            fields["Offset"] = .ints([-2,5,6]); fields["Metadata"] = .compound(["Name":.string("Keep me")])
            let root: NBT = version == 3 ? .compound(["Schematic":.compound(fields)]) : .compound(fields)
            try Deflater.encode(NBTWriter.encode(root),gzip: true).write(to: input)
            let source = try StructureSource(file: input)
            try source.saveCopy(source.clipboard,to: output)
            let saved = try StructureSource(file: output),body = saved.root["Schematic"] ?? saved.root
            XCTAssertEqual(body["Version"]?.integer,version)
            XCTAssertEqual(body["Offset"],.ints([-2,5,6]))
            XCTAssertEqual(body["Metadata"]?["Name"]?.text,"Keep me")
        }
    }
}
