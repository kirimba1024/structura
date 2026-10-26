import Document
import Voxel
import WorldModel
import Foundation
import XCTest

final class DocumentContextTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])

    private func source(version: Int = 3955) -> DocumentSource {
        let column = ChunkColumn(address: .init(x: 0,z: 0),dataVersion: version,
            sections: [0:SectionPage(y: 0,palette: [stone],indices: [UInt16](repeating: 0,count: 4096))],sourceBytes: 0,fingerprint: 0)
        return DocumentSource(column: column,digest: Data([1]))
    }

    func testWorldRulesApplyWithoutGrantingSaveAccess() async throws {
        let source = source(),context = MemoryDocumentContext(isWorld: true,height: WorldHeight(minimum: 0,height: 16))
        let document = WorldDocument(world: context.url,context: context) { _ in source }
        let outside = BlockPosition(x: 0,y: 16,z: 0)
        do {
            _ = try await document.fill(BlockSelection(outside,outside),with: stone,id: UUID())
            XCTFail("A document without a writer bypassed the dimension height")
        } catch { XCTAssertTrue(error.localizedDescription.contains("height range")) }
        _ = try await document.fill(BlockSelection(.zero,.zero),with: .air,id: UUID())
        let current = try await document.column(.init(x: 0,z: 0))
        XCTAssertEqual(current?.sections[0]?.state(0,0,0),.air)
        do { _ = try await document.save(); XCTFail("A read context granted Save access") } catch {}
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(.init(x: 0,z: 0))
        XCTAssertEqual(restored?.sections[0]?.state(0,0,0),stone)
    }

    func testUnsupportedWorldVersionCannotBypassValidationWithoutAWriter() async throws {
        let source = source(version: 3956),context = MemoryDocumentContext(isWorld: true,height: .overworld)
        let document = WorldDocument(world: context.url,context: context) { _ in source }
        do { _ = try await document.fill(BlockSelection(.zero,.zero),with: .air,id: UUID()); XCTFail("Edited an unsupported world version") }
        catch { XCTAssertTrue(error.localizedDescription.contains("read-only")) }
        let status = await document.status()
        XCTAssertFalse(status.isDirty); XCTAssertFalse(status.canUndo)
    }

    func testAnUnsavedStructureCanGrowUsingItsContext() async throws {
        let source = source(),context = MemoryDocumentContext(isWorld: false,structureVersion: 3955)
        let document = WorldDocument(world: context.url,bounds: BlockSelection(.zero,.zero),context: context) { address in
            address == source.column.address ? source : nil
        }
        let point = BlockPosition(x: 16,y: 0,z: 0),extent = BlockSelection(.zero,point)
        _ = try await document.growStructure(to: extent,id: UUID())
        _ = try await document.fill(BlockSelection(point,point),with: stone,id: UUID())
        let column = try await document.buildingColumn(point.column),bounds = await document.bounds
        XCTAssertEqual(bounds,extent)
        XCTAssertEqual(column?.sections[0]?.state(0,0,0),stone)
        let writer = await document.persistence
        XCTAssertNil(writer)
    }
}

private struct MemoryDocumentContext: DocumentContext {
    let isWorld: Bool
    var structureVersion: Int? = nil
    var height: WorldHeight? = nil
    var url: URL { URL(fileURLWithPath: "/in-memory/context") }
    func growthInfo() throws -> DocumentGrowthInfo { DocumentGrowthInfo(version: 3955,height: height ?? .overworld) }
    func editingHeight() throws -> WorldHeight? { height }
}
