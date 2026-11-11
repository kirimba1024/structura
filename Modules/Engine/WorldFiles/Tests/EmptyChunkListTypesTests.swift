import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class EmptyChunkListTypesTests: XCTestCase {
    func testBlockSaveAndUndoKeepEmptyBlockEntityListTypesAndNames() async throws {
        for version in [3465, 3955] {
            for key in ["block_entities", "TileEntities"] {
                for kind: UInt8 in [0, 10] {
                    let fixture = try SaveWorldFixture(version: version)
                    defer { fixture.remove() }
                    let empty = NBT.list(type: kind, [])
                    var fields = try SaveWorldFixture.fields(XCTUnwrap(fixture.original[SaveWorldFixture.first]))
                    fields["block_entities"] = nil
                    fields["TileEntities"] = nil
                    fields[key] = empty
                    try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("region"))
                    let document = fixture.document()
                    let point = SaveWorldFixture.point
                    _ = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
                    _ = try await document.save()
                    XCTAssertEqual(try fixture.root()[key], empty, "\(version), \(key), tag \(kind)")
                    XCTAssertNil(try fixture.root()[key == "block_entities" ? "TileEntities" : "block_entities"])
                    XCTAssertEqual(try fixture.root()["test:foreign"], SaveWorldFixture.typed)
                    _ = try await document.undo(id: UUID())
                    _ = try await document.save()
                    XCTAssertEqual(try fixture.root()[key], empty, "Undo: \(version), \(key), tag \(kind)")
                    let source = try XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))
                    XCTAssertEqual(try AnvilReader.payload(source), fixture.neighborPayload)
                }
            }
        }
    }
}
