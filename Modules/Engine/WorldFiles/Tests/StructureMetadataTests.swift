import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import WorldModel

final class StructureMetadataTests: XCTestCase {
    func testDocumentReopensAtItsOriginWhileGameExportKeepsOnlyUserMetadata() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let extent = value.selection(at: .init(x: -17, y: -2, z: 31))
        let userNBT = NBT.compound(["StructuraOrigin": .string("user nested field"), "Long": .long(9_007_199_254_740_993)])
        for format in ["nbt", "schem", "litematic", "mcstructure", "schematic"] {
            let input = folder.appendingPathComponent("input." + format)
            try StructureFormat.write(value, to: input)
            var root = try StructureFormat.decode(Data(contentsOf: input), format: StructureFileFormat(fileExtension: format) ?? .nbt)
            guard case .compound(var fields) = root else { return XCTFail() }
            fields["StructuraUserData"] = userNBT
            fields["StructuraOrigin"] = .ints([Int32(extent.lower.x), Int32(extent.lower.y), Int32(extent.lower.z)])
            fields["StructuraImportedHistory"] = .string("retired")
            root = .compound(fields)
            try StructureFormat.writeRoot(root, to: input)
            let source = try StructureSource(file: input)
            let document = folder.appendingPathComponent("saved." + format)
            let game = folder.appendingPathComponent("game." + format)
            try source.encoded(source.clipboard, to: document, extent: extent).write(to: document)
            let reopened = try StructureSource(file: document)
            XCTAssertEqual(reopened.bounds, extent, format)
            try reopened.export(reopened.clipboard, to: game)
            let exported = try StructureSource(file: game)
            XCTAssertNil(exported.root["StructuraOrigin"], format)
            XCTAssertNil(exported.root["StructuraImportedHistory"], format)
            XCTAssertEqual(exported.root["StructuraUserData"], userNBT, format)
            XCTAssertEqual(exported.clipboard.indices, reopened.clipboard.indices, format)
        }
    }
}
