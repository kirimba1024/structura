import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class DocumentSequenceTests: XCTestCase {
    func testSequenceWithSeed17() async throws { try await run(seed: 17) }
    func testSequenceWithSeed3955() async throws { try await run(seed: 3955) }
    func testSequenceWithSeedA17E() async throws { try await run(seed: 0xA17E) }

    private func run(seed: UInt64) async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let reader = AnvilReader(world: world)
        var decoder = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(.init(x: 0, z: 0)))))
        let template = try SaveWorldFixture.fields(decoder.read())
        let points = [BlockPosition(x: 1, y: 1, z: 1), .init(x: 17, y: 1, z: 1), .init(x: 1, y: 1, z: 17), .init(x: 17, y: 1, z: 17)]
        var columns: [ColumnAddress: Data] = [:]
        for point in points {
            var fields = template
            fields["xPos"] = .int(Int32(point.column.x))
            fields["zPos"] = .int(Int32(point.column.z))
            columns[point.column] = try NBTWriter.encode(.compound(fields))
        }
        try AnvilWriter.write(columns, to: world.appendingPathComponent("region"))
        let document = WorldDocument(world: world, persistence: DocumentPersistence.world(world)) { try DocumentPersistence.world(world).source($0) }
        let states = [
            BlockState(name: "minecraft:stone", properties: [:]), .air, SaveWorldFixture.glass, BlockState(name: "minecraft:gold_block", properties: [:]),
        ]
        var snapshots = [[BlockState](repeating: states[0], count: points.count)]
        var cursor = 0
        var saved = snapshots[0]
        var random = seed
        func next() -> UInt64 {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return random >> 32
        }
        func record(_ cells: [BlockState]) {
            guard cells != snapshots[cursor] else { return }
            snapshots.removeSubrange((cursor + 1)..<snapshots.count)
            snapshots.append(cells)
            cursor += 1
        }
        for step in 0..<100 {
            let action = Int(next() % 8)
            let index = Int(next() % 4)
            let point = points[index]
            let selection = BlockSelection(point, point)
            var current = snapshots[cursor]
            switch action {
            case 0...2:
                let state = states[Int(next() % 4)]
                let change = try await document.fill(selection, with: state, id: UUID())
                XCTAssertEqual(change.changedBlocks, current[index] == state ? 0 : 1, "seed \(seed), step \(step)")
                current[index] = state
                record(current)
            case 3, 4:
                let source = (index + 1 + Int(next() % 3)) % 4
                let from = points[source]
                let value = try await document.readSelection(BlockSelection(from, from))
                XCTAssertEqual(value.state(.zero), current[source], "seed \(seed), step \(step)")
                var edits = [RegionEdit(selection: selection, pasting: value)]
                if action == 4 {
                    edits.insert(RegionEdit(selection: BlockSelection(from, from), state: .air), at: 0)
                    current[source] = .air
                }
                current[index] = snapshots[cursor][source]
                _ = try await document.edit(edits, label: action == 4 ? "Move" : "Paste", id: UUID())
                record(current)
            case 5:
                if cursor > 0 {
                    _ = try await document.undo(id: UUID())
                    cursor -= 1
                }
            case 6:
                if cursor + 1 < snapshots.count {
                    _ = try await document.redo(id: UUID())
                    cursor += 1
                }
            default:
                _ = try await document.save()
                saved = snapshots[cursor]
            }
            let label = "seed \(seed), step \(step), action \(action)"
            for i in points.indices {
                let p = points[i]
                let column = try await document.column(p.column)
                XCTAssertEqual(column?.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15), snapshots[cursor][i], label)
                XCTAssertEqual(try reader.read(p.column)?.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15), saved[i], label)
            }
            let status = await document.status()
            let history = await document.history()
            XCTAssertEqual(history.cursor, cursor, label)
            XCTAssertEqual(history.entries.count, snapshots.count - 1, label)
            XCTAssertEqual(status.isDirty, snapshots[cursor] != saved, label)
            XCTAssertEqual(status.canUndo, cursor > 0, label)
            XCTAssertEqual(status.canRedo, cursor + 1 < snapshots.count, label)
        }
        _ = try await document.save()
        try await verifyReopened(world, points: points, expected: snapshots[cursor], seed: seed)
    }

    private func verifyReopened(_ world: URL, points: [BlockPosition], expected: [BlockState], seed: UInt64) async throws {
        let reopened = WorldDocument(world: world, persistence: DocumentPersistence.world(world)) { try DocumentPersistence.world(world).source($0) }
        let status = await reopened.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(status.canRedo)
        for i in points.indices {
            let p = points[i]
            let column = try await reopened.column(p.column)
            XCTAssertEqual(column?.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15), expected[i], "reopen seed \(seed)")
        }
    }
}
