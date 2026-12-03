import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Document

final class LocalLightingTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    private actor SourceReads {
        var addresses: [ColumnAddress] = []

        func record(_ address: ColumnAddress) { addresses.append(address) }
    }

    func testEqualLightPaintReadsOnlyTheEditedColumn() async throws {
        let point = BlockPosition(x: 8, y: 3, z: 8)
        let columns = terrain(around: point)
        let reads = SourceReads()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/equal-light-paint")) { address in
            await reads.record(address)
            return columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let andesite = BlockState(name: "minecraft:andesite", properties: [:])
        let preparation = try await document.prepareEdit([RegionEdit(selection: .init(point, point), state: andesite)], label: "Paint", context: [point.column])
        let addresses = await reads.addresses
        XCTAssertEqual(addresses, [point.column])
        XCTAssertEqual(Set(preparation.after.keys), [point.column])
        XCTAssertEqual(preparation.after[point.column]?.light, preparation.before[point.column]?.light)
        let applied = try await document.apply(preparation.edit, id: UUID())
        XCTAssertTrue(try XCTUnwrap(applied).view.lighting.isEmpty)
    }

    private func terrain(
        around point: BlockPosition, additions: [BlockPosition: BlockState] = [:], emitters: [BlockPosition] = []
    ) -> [ColumnAddress: ChunkColumn] {
        var blocks: [BlockPosition: BlockState] = [:]
        for address in [point.column] + point.column.neighbors {
            for y in 0...3 {
                for z in 0..<16 {
                    for x in 0..<16 {
                        blocks[.init(x: address.x * 16 + x, y: y, z: address.z * 16 + z)] = stone
                    }
                }
            }
        }
        blocks.merge(additions) { _, new in new }
        for emitter in emitters { blocks[emitter] = .init(name: "minecraft:torch", properties: [:]) }
        return MeshColumnsFixture.columns(blocks, around: point) { cell in
            guard cell.y > 3 else { return 0 }
            let emission = emitters.map { max(0, 14 - abs(cell.x - $0.x) - abs(cell.y - $0.y) - abs(cell.z - $0.z)) }.max() ?? 0
            return 0xf0 | UInt8(emission)
        }
    }

    private func document(_ columns: [ColumnAddress: ChunkColumn]) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/local-light-" + UUID().uuidString)) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
    }

    private func sample(_ columns: [ColumnAddress: ChunkColumn], _ point: BlockPosition) throws -> UInt8 {
        try XCTUnwrap(columns[point.column]?.savedLight(x: point.x, y: point.y, z: point.z))
    }

    private func sample(_ doc: WorldDocument, _ point: BlockPosition) async throws -> UInt8 {
        let column = try await doc.column(point.column)
        return try XCTUnwrap(column?.savedLight(x: point.x, y: point.y, z: point.z))
    }

    private func assertSample(_ doc: WorldDocument, _ point: BlockPosition, equals expected: UInt8, file: StaticString = #filePath, line: UInt = #line)
        async throws
    {
        let value = try await sample(doc, point)
        XCTAssertEqual(value, expected, file: file, line: line)
    }

    func testEraseOpensFullSkylightAcrossSignedSeamsInPreviewImmediateAndHistory() async throws {
        for x in [-1, 15] {
            let point = BlockPosition(x: x, y: 3, z: 8)
            let columns = terrain(around: point)
            let doc = document(columns)
            let edit = RegionEdit(selection: .init(point + SIMD3(-1, -2, -1), point + SIMD3(1, 0, 1)), state: .air)
            let prepared = try await doc.prepareEdit([edit], label: "Erase", context: [])
            XCTAssertEqual(try sample(prepared.before, point), 0)
            for y in 1...3 { XCTAssertEqual(try sample(prepared.after, .init(x: x, y: y, z: 8)), 0xf0) }
            XCTAssertEqual(try sample(prepared.after, .init(x: x, y: 0, z: 8)), 0)
            XCTAssertEqual(try sample(prepared.after, point + SIMD3(3, 0, 0)), 0)
            XCTAssertEqual(try sample(columns, point), 0)
            XCTAssertTrue(prepared.after.values.allSatisfy { $0.lightIssues?.isEmpty != false })
            _ = try await doc.apply(prepared.edit, id: UUID())
            try await assertSample(doc, point + SIMD3(0, -2, 0), equals: 0xf0)
            let immediate = document(columns)
            _ = try await immediate.edit([edit], label: "Erase", id: UUID())
            for address in prepared.after.keys {
                let current = try await immediate.column(address)
                XCTAssertEqual(current?.light, prepared.after[address]?.light)
            }
            _ = try await doc.undo(id: UUID())
            try await assertSample(doc, point, equals: 0)
            _ = try await doc.redo(id: UUID())
            try await assertSample(doc, point, equals: 0xf0)
            let history = await doc.history()
            XCTAssertEqual(history.entries.count, 1)
        }
    }

    func testAddingARoofRemovesDirectSkyButKeepsSideLightAndUntouchedGround() async throws {
        let point = BlockPosition(x: 8, y: 5, z: 8)
        let columns = terrain(around: point)
        let doc = document(columns)
        let roof = RegionEdit(selection: .init(point + SIMD3(-1, 0, -1), point + SIMD3(1, 0, 1)), state: stone)
        let prepared = try await doc.prepareEdit([roof], label: "Roof", context: [])
        XCTAssertEqual(try sample(prepared.after, point), 0)
        XCTAssertEqual(try sample(prepared.after, point + SIMD3(0, -1, 0)), 0xd0)
        XCTAssertEqual(try sample(prepared.after, point + SIMD3(5, -1, 0)), 0xf0)
        _ = try await doc.apply(prepared.edit, id: UUID())
        _ = try await doc.undo(id: UUID())
        try await assertSample(doc, point + SIMD3(0, -1, 0), equals: 0xf0)
        _ = try await doc.redo(id: UUID())
        try await assertSample(doc, point + SIMD3(0, -1, 0), equals: 0xd0)
    }

    func testRemovingOneEmitterClearsItsLightAcrossAChunkAndKeepsTheOtherEmitter() async throws {
        let first = BlockPosition(x: 15, y: 7, z: 8)
        let second = first + SIMD3(5, 0, 0)
        for emitters in [[first], [first, second]] {
            let columns = terrain(around: first, emitters: emitters)
            let doc = document(columns)
            let prepared = try await doc.prepareEdit([RegionEdit(selection: .init(first, first), state: .air)], label: "Erase torch", context: [])
            for offset in 0...12 {
                let point = first + SIMD3(offset, 0, 0)
                let expected = emitters.count == 1 ? 0 : max(0, 14 - abs(point.x - second.x))
                XCTAssertEqual(try sample(prepared.after, point), 0xf0 | UInt8(expected))
            }
            XCTAssertEqual(try sample(columns, first), 0xfe)
            _ = try await doc.apply(prepared.edit, id: UUID())
            _ = try await doc.undo(id: UUID())
            try await assertSample(doc, first, equals: 0xfe)
            _ = try await doc.redo(id: UUID())
            try await assertSample(doc, first, equals: emitters.count == 1 ? 0xf0 : 0xf9)
        }
    }

    func testWaterAttenuatesAnOpenedShaftAndARealSlabFaceClosesIt() async throws {
        let point = BlockPosition(x: 8, y: 4, z: 8)
        let columns = terrain(around: point)
        let doc = document(columns)
        let shaft = RegionEdit(selection: .init(point + SIMD3(0, -3, 0), point), state: .air)
        _ = try await doc.edit([shaft], label: "Shaft", id: UUID())
        _ = try await doc.fill(.init(point, point), with: BlockCatalog.resolve("water"), id: UUID())
        for (offset, expected) in [(0, 14), (-1, 13), (-2, 12), (-3, 11)] {
            try await assertSample(doc, point + SIMD3(0, offset, 0), equals: UInt8(expected << 4))
        }
        _ = try await doc.fill(.init(point, point), with: BlockCatalog.resolve("stone_slab[type=bottom]"), id: UUID())
        try await assertSample(doc, point, equals: 0xf0)
        for offset in -3 ... -1 { try await assertSample(doc, point + SIMD3(0, offset, 0), equals: 0) }
        _ = try await doc.undo(id: UUID())
        try await assertSample(doc, point + SIMD3(0, -3, 0), equals: 0xb0)
    }

    func testRemovingAnEmitterNeverCreatesSkylightInAWorldWithoutASkyChannel() async throws {
        let point = BlockPosition(x: 15, y: 7, z: 8)
        let columns = terrain(around: point, emitters: [point]).mapValues { column in
            var result = column
            result.light = column.light?.mapValues { SavedLightSection(sky: nil, block: $0.block) }
            return result
        }
        let doc = document(columns)
        let prepared = try await doc.prepareEdit([RegionEdit(selection: .init(point, point), state: .air)], label: "Erase torch", context: [])
        XCTAssertEqual(try sample(prepared.after, point), 0)
        XCTAssertTrue(prepared.after.values.allSatisfy { $0.light?.values.allSatisfy { $0.sky == nil } == true })
        _ = try await doc.apply(prepared.edit, id: UUID())
        _ = try await doc.undo(id: UUID())
        try await assertSample(doc, point, equals: 14)
    }

    func testUnknownPropertiesRemainUncalculatedAndTheirReasonIsVisible() async throws {
        let point = BlockPosition(x: 8, y: 3, z: 8)
        let columns = terrain(around: point, additions: [point: .init(name: "example:unknown", properties: [:])])
        let doc = document(columns)
        let prepared = try await doc.prepareEdit([RegionEdit(selection: .init(point, point), state: .air)], label: "Erase unknown", context: [])
        XCTAssertEqual(try sample(prepared.after, point), 0)
        XCTAssertTrue(prepared.after[point.column]?.localLightIssues?.contains(where: { $0.contains("Local lighting is incomplete") }) == true)
        XCTAssertEqual(prepared.after[point.column]?.light, columns[point.column]?.light)
        XCTAssertEqual(prepared.after[point.column]?.savedLight(x: point.x, y: 64, z: point.z), 0xf0)
    }

    func testMissingColumnDoesNotBecomeAnAirSource() async throws {
        let point = BlockPosition(x: 15, y: 3, z: 8)
        let columns = terrain(around: point).filter { $0.key == point.column }
        let doc = document(columns)
        let prepared = try await doc.prepareEdit([RegionEdit(selection: .init(point + SIMD3(0, -2, 0), point), state: .air)], label: "Edge shaft", context: [])
        XCTAssertEqual(Set(prepared.after.keys), [point.column])
        XCTAssertEqual(try sample(prepared.after, point + SIMD3(0, -2, 0)), 0xf0)
        XCTAssertNil(prepared.after[point.column.offset(1, 0)])
    }

    func testSelectiveUndoRecalculatesLightingWithoutUndoingTheLaterRoof() async throws {
        let point = BlockPosition(x: 8, y: 3, z: 8)
        let doc = document(terrain(around: point))
        let first = try await doc.fill(.init(point, point), with: .air, id: UUID())
        let identifier = try XCTUnwrap(first.commandID)
        let roof = point + SIMD3(5, 2, 0)
        _ = try await doc.fill(.init(roof, roof), with: stone, id: UUID())
        let revision = await doc.revision
        _ = try await doc.undoOnly(identifier, revision: revision, id: UUID())
        try await assertSample(doc, point, equals: 0)
        try await assertSample(doc, roof, equals: 0)
        let column = try await doc.column(point.column)
        XCTAssertEqual(column?.sections[0]?.state(roof.x & 15, roof.y & 15, roof.z & 15), stone)
        _ = try await doc.undo(id: UUID())
        try await assertSample(doc, point, equals: 0xf0)
    }

    func testPreparedLightRoundTripsWithTheCommandAndChangesTheNeighbourMeshKey() async throws {
        let point = BlockPosition(x: 15, y: 7, z: 8)
        let columns = terrain(around: point, emitters: [point])
        let doc = document(columns)
        let prepared = try await doc.prepareEdit([RegionEdit(selection: .init(point, point), state: .air)], label: "Erase torch", context: [])
        let encoded = try JSONEncoder().encode(prepared.edit.command)
        let command = try JSONDecoder().decode(DocumentCommand.self, from: encoded)
        var view = DocumentView()
        let neighbour = point.column.offset(1, 0)
        let original = Data([1, 2, 3])
        let before = view.key(original, at: neighbour)
        try view.apply(command, forward: true)
        XCTAssertNotEqual(view.key(original, at: neighbour), before)
        XCTAssertEqual(view.column(columns[neighbour]!).light, prepared.after[neighbour]?.light)
        try view.apply(command, forward: false)
        XCTAssertEqual(view.key(original, at: neighbour), before)
        XCTAssertEqual(view.column(columns[neighbour]!).light, columns[neighbour]?.light)
    }

    func testCancellationNeverMutatesTheSourceSamples() throws {
        let point = BlockPosition(x: 8, y: 3, z: 8)
        let before = terrain(around: point)
        var after = before
        let source = before[point.column]!
        var page = source.sections[0]!
        var indices = Array(page.indices)
        indices[point.index] = 0
        page = SectionPage(y: 0, palette: page.palette, indices: indices)
        after[point.column] = ChunkColumn(address: point.column, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0, light: source.light)
        var mask = Data(count: 512)
        mask[point.index >> 3] |= 1 << (point.index & 7)
        XCTAssertThrowsError(
            try LightPropagation.calculate(before: before, after: after, changed: [point.column: [0: mask]], height: nil) {
                throw CancellationError()
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try sample(before, point), 0)
        XCTAssertEqual(before[point.column]?.light, source.light)
    }
}
