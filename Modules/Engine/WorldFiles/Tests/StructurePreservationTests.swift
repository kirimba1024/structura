import TestSupport
import Voxel
import Meshing
import MapsCore
import WorldModel
import Formats
import WorldFiles
@testable import WorldModel
import XCTest

final class StructurePreservationTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        return folder
    }

    private func structure(entities: [NBT] = []) throws -> NBT {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(8,2,1),palette: [.air],indices: Array(repeating: 0,count: 16),objects: [],entities: entities)
        return try StructureFormat.root(value,spongeVersion: nil)
    }

    private func pig(_ x: Double,uuid: [Int32]? = nil) -> NBT {
        var fields: [String: NBT] = ["id":.string("minecraft:pig"),"Pos":.list(type: 6,[.double(x),.double(0),.double(0.5)])]
        if let uuid { fields["UUID"] = .ints(uuid) }
        return .compound(fields)
    }

    private func adding(_ key: String,_ value: NBT,to root: NBT,at components: [NBTPath.Component]) throws -> NBT {
        let path = NBTPath(components: components)
        guard case .compound(var fields)? = path.value(in: root) else { throw WorldError.invalid("Missing fixture record") }
        fields[key] = value
        return try path.replacing(in: root,with: .compound(fields))
    }

    func testNativeWidthDoesNotInheritSpongeShortLimit() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        var indices = Array(repeating: BlockClipboard.omitted,count: 65_536)
        indices[65_535] = 0
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(65_536,1,1),palette: [.air],indices: indices,objects: [])
        let file = folder.appendingPathComponent("wide.nbt")
        try StructureFormat.write(value,to: file)
        let restored = try StructureFormat.read(file)
        XCTAssertEqual(restored.size,value.size); XCTAssertEqual(restored.indices,value.indices)
        XCTAssertThrowsError(try StructureFormat.root(value,spongeVersion: 2))
    }

    func testStrictConversionReportsUnknownBlockAndEntityRecordFieldsBeforeWriting() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt"),output = folder.appendingPathComponent("converted.schem")
        var root = try structure(entities: [pig(0.5,uuid: [1,2,3,4])])
        root = try adding("CustomBlock",.long(42),to: root,at: [.key("blocks"),.index(0)])
        root = try adding("CustomEntity",.string("Keep"),to: root,at: [.key("entities"),.index(0)])
        try StructureFormat.writeRoot(root,to: input)
        let before = try Data(contentsOf: input),existing = Data([1,2,3])
        try existing.write(to: output)
        XCTAssertThrowsError(try StructureConversion.convert(input,to: output)) { XCTAssertTrue($0.localizedDescription.contains("record fields")) }
        XCTAssertEqual(try Data(contentsOf: output),existing)
        let result = try StructureConversion.convert(input,to: output,strict: false)
        XCTAssertTrue(result.warnings.contains { $0.contains("CustomBlock") })
        XCTAssertTrue(result.warnings.contains { $0.contains("entity record") })
        XCTAssertEqual(try Data(contentsOf: input),before)
    }

    func testStrictConversionReportsPaletteFieldsAndNativeRoundTripPreservesTheirTypes() throws {
        for alternate in [false,true] {
            let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
            let input = folder.appendingPathComponent("source.nbt"),output = folder.appendingPathComponent("converted.schem")
            let native = folder.appendingPathComponent("native.nbt")
            var root = try adding("CustomPalette",.long(9_007_199_254_740_993),to: structure(),at: [.key("palette"),.index(0)])
            root = try adding("EmptyLongList",.list(type: 4,[]),to: root,at: [.key("palette"),.index(0)])
            if alternate {
                var fields = try SaveWorldFixture.fields(root)
                fields["palettes"] = .list(type: 9,[try XCTUnwrap(fields["palette"]),try XCTUnwrap(fields["palette"])])
                fields["palette"] = nil; root = .compound(fields)
            }
            try StructureFormat.writeRoot(root,to: input)
            let before = try Data(contentsOf: input),existing = Data([1,2,3])
            XCTAssertThrowsError(try StructureConversion.convert(input,to: output)) { XCTAssertTrue($0.localizedDescription.contains("Palette entry fields")) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            try existing.write(to: output)
            XCTAssertThrowsError(try StructureConversion.convert(input,to: output))
            XCTAssertEqual(try Data(contentsOf: output),existing)
            let result = try StructureConversion.convert(input,to: output,strict: false)
            XCTAssertTrue(result.warnings.contains { $0.contains("CustomPalette") && $0.contains("EmptyLongList") })
            XCTAssertTrue(try StructureConversion.convert(input,to: native).warnings.isEmpty)
            let restored = try StructureFormat.decode(Data(contentsOf: native),text: false)
            XCTAssertEqual(restored[alternate ? "palettes" : "palette"],root[alternate ? "palettes" : "palette"])
            XCTAssertEqual(try Data(contentsOf: input),before)
        }
    }

    func testNativeSaveKeepsEntityRecordMetadataWhenMovingAndGrowing() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt"),output = folder.appendingPathComponent("moved.nbt")
        var root = try structure(entities: [pig(1.5,uuid: [1,2,3,4])])
        root = try adding("CustomEntity",.long(9_007_199_254_740_993),to: root,at: [.key("entities"),.index(0)])
        try StructureFormat.writeRoot(root,to: input)
        let before = try Data(contentsOf: input),source = try StructureSource(file: input)
        var moved = source.clipboard
        moved.entities = try EntityTree.translated(moved.entities ?? [],by: SIMD3(2,0,0))
        let extent = BlockSelection(BlockPosition(x: -1,y: 0,z: 0),BlockPosition(x: 6,y: 1,z: 0))
        try source.export(moved,to: output,extent: extent)
        let restored = try StructureFormat.decode(Data(contentsOf: output),text: false)
        XCTAssertEqual(restored["entities"]?.items.first?["CustomEntity"],.long(9_007_199_254_740_993))
        XCTAssertEqual(try StructureFormat.read(output).entities?.first?["UUID"],.ints([1,2,3,4]))
        XCTAssertEqual(try EntityTree.position(StructureFormat.read(output).entities![0]),SIMD3(3.5,0,0.5))
        XCTAssertEqual(try Data(contentsOf: input),before)
    }

    func testAmbiguousEntityRecordMappingRefusesInsteadOfDroppingMetadata() throws {
        let folder = try folder(); defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt"),output = folder.appendingPathComponent("moved.nbt")
        var root = try structure(entities: [pig(1.5),pig(2.5)])
        root = try adding("CustomEntity",.long(10),to: root,at: [.key("entities"),.index(0)])
        try StructureFormat.writeRoot(root,to: input)
        let source = try StructureSource(file: input)
        var changed = source.clipboard
        changed.entities = [pig(5.5),pig(6.5)]
        XCTAssertThrowsError(try source.export(changed,to: output)) { XCTAssertTrue($0.localizedDescription.contains("ambiguous")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
