import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class PaintingMirrorBugTests: XCTestCase {
    private let variants: [(String, SIMD2<Int>)] = [
        ("kebab", SIMD2(1, 1)), ("pool", SIMD2(2, 1)), ("wanderer", SIMD2(1, 2)),
        ("match", SIMD2(2, 2)), ("endboss", SIMD2(3, 3)), ("burning_skull", SIMD2(4, 4)),
    ]

    func testCopyAndMoveKeepPaintingCenterWallAndIdentityThroughSavedHistory() async throws {
        let directions: [BlockDirection] = [.north, .south, .east, .west]
        let operations: [(BlockAxis, Bool)] = [(.x, true), (.y, true), (.z, true), (.y, false)]
        for (index, entry) in variants.enumerated() {
            for (order, operation) in operations.enumerated() {
                for copy in [false, true] {
                    try await scenario(
                        variant: entry.0, blocks: entry.1, direction: directions[(index + order) % 4],
                        axis: operation.0, mirror: operation.1, copy: copy)
                }
            }
        }
    }

    private func scenario(variant: String, blocks: SIMD2<Int>, direction: BlockDirection, axis: BlockAxis, mirror: Bool, copy: Bool) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".nbt")
        defer { try? FileManager.default.removeItem(at: file) }
        let directionIndex = try XCTUnwrap([BlockDirection.south, .west, .north, .east].firstIndex(of: direction))
        var fields = NBTCompound([
            "id": .string("minecraft:painting"), "variant": .string("minecraft:" + variant), "facing": .byte(Int8(directionIndex)),
            "TileX": .int(2), "TileY": .int(2), "TileZ": .int(2), "UUID": .ints([1, 2, 3, 4]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        let attachment = try XCTUnwrap(EntityAttachment.read(.compound(fields), dataVersion: 3955))
        let center = attachment.position(fallback: .zero, pixels: SIMD2(blocks.x * 16, blocks.y * 16))
        fields["Pos"] = .list(type: 6, [.double(center.x), .double(center.y), .double(center.z)])
        fields["Rotation"] = .list(type: 5, [.float(Float(attachment.angles.x)), .float(Float(attachment.angles.y))])
        let node = NBT.compound(fields)
        let size = SIMD3(16, 8, 8)
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for point in try supports(node, blocks: blocks) { cells[point.x + point.z * size.x + point.y * size.x * size.z] = 1 }
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: cells, objects: [], entities: [node])
        try StructureFormat.write(value, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let selection = BlockSelection(.zero, .init(x: 7, y: 7, z: 7))
        let captured = try await document.readSelection(SelectionRequest(selection: selection))
        let origin = BlockPosition(x: copy ? 8 : 0, y: 0, z: 0)
        let initial = PlacementPlan(clipboard: captured.value, origin: origin, source: copy ? nil : captured)
        let plan = try initial.transformed(BlockTransform(axis: axis, mirror: mirror))
        let expected = try EntityTree.position(XCTUnwrap(plan.clipboard.entities?.first)) + origin.vector
        let before = try Data(contentsOf: file)
        let prepared = try await document.prepareEdit(plan.edits(), label: plan.label, context: [.init(x: 0, z: 0)])
        XCTAssertEqual(try Data(contentsOf: file), before)
        _ = try await document.apply(prepared.edit, id: UUID())
        var accepted: NBT?
        for step in ["save", "undo", "redo"] {
            if step == "undo" { _ = try await document.undo(id: UUID()) }
            if step == "redo" { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let saved = try StructureSource(file: file)
            let roots = saved.clipboard.entities ?? []
            XCTAssertEqual(roots.count, copy && step != "undo" ? 2 : 1)
            let target = try XCTUnwrap(roots.first { copy && step != "undo" ? EntityIdentity($0) != EntityIdentity(node) : true })
            XCTAssertEqual(try EntityTree.position(target), step == "undo" ? center : expected)
            XCTAssertEqual(target["Foreign"], node["Foreign"])
            XCTAssertEqual(target["Empty"], node["Empty"])
            if copy && step != "undo" {
                XCTAssertNotEqual(EntityIdentity(target), EntityIdentity(node))
                XCTAssertEqual(roots.first { EntityIdentity($0) == EntityIdentity(node) }, node)
            } else {
                XCTAssertEqual(target["UUID"], node["UUID"])
            }
            for painting in roots {
                let current = try XCTUnwrap(EntityAttachment.read(painting, dataVersion: 3955))
                XCTAssertEqual(current.position(fallback: .zero, pixels: SIMD2(blocks.x * 16, blocks.y * 16)), try EntityTree.position(painting))
                for point in try supports(painting, blocks: blocks) { XCTAssertEqual(saved.clipboard.state(point)?.name, "minecraft:stone") }
            }
            if step == "save" { accepted = target }
            if step == "redo" { XCTAssertEqual(target, accepted) }
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            if let output = ProcessInfo.processInfo.environment["STRUCTURA_PAINTING_PROBE"] {
                let name = "\(variant)_\(direction.rawValue)_\(axis.rawValue)_\(mirror)_\(copy)_\(step).nbt"
                try Data(contentsOf: file).write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
            }
        }
    }

    private func supports(_ node: NBT, blocks: SIMD2<Int>) throws -> [BlockPosition] {
        let attachment = try XCTUnwrap(EntityAttachment.read(node, dataVersion: 3955))
        let center = attachment.position(fallback: .zero, pixels: SIMD2(blocks.x * 16, blocks.y * 16))
        let normal = SIMD3<Double>(attachment.direction.vector)
        return try (0..<blocks.y).flatMap { y in
            try (0..<blocks.x).map { x in
                let point =
                    center + attachment.basis.right * (Double(x) + 0.5 - Double(blocks.x) / 2)
                    + attachment.basis.up * (Double(y) + 0.5 - Double(blocks.y) / 2) - normal * 0.53125
                return try BlockPosition.containing(point)
            }
        }
    }
}
