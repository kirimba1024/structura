import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class VillagerReferenceTransformTests: XCTestCase {
    private let dimension = "minecraft:overworld"
    private let names = ["home", "job_site", "potential_job_site", "meeting_point"]

    func testStructureMovesItsReferencesAndKeepsOtherDimensionsAndForeignData() throws {
        let original = entity(externalJob: true)
        let moved = try EntityTree.translated(
            [original], by: SIMD3(32, 0, 0), dataVersion: 3955, scope: .structureIn(dimension),
            destinationDimension: "minecraft:the_nether")[0]
        for name in ["home", "potential_job_site", "meeting_point"] {
            let value = moved["Brain"]?["memories"]?["minecraft:" + name]?["value"]
            XCTAssertEqual(value?["pos"], .ints([33, 2, 3]))
            XCTAssertEqual(value?["dimension"], .string("minecraft:the_nether"))
        }
        for name in ["minecraft:job_site", "foreign:home", "minecraft:last_slept"] {
            XCTAssertEqual(moved["Brain"]?["memories"]?[name], original["Brain"]?["memories"]?[name])
        }
        XCTAssertEqual(moved["Foreign"], original["Foreign"])
        for scope: ObjectAnchors.Scope in [.entity, .structure] {
            let changed = try EntityTree.translated([original], by: SIMD3(2, 0, 0), dataVersion: 3955, scope: scope)[0]
            XCTAssertEqual(changed["Brain"], original["Brain"])
        }
        guard case .compound(var fields) = original else { return XCTFail("Missing fixture") }
        fields["id"] = .string("minecraft:pig")
        let pig = NBT.compound(fields)
        XCTAssertEqual(
            try EntityTree.translated([pig], by: SIMD3(2, 0, 0), dataVersion: 3955, scope: .structureIn(dimension))[0]["Brain"], pig["Brain"])
        fields["UUID"] = .ints([9, 8, 7, 6])
        fields["Passengers"] = .list(type: 10, [original])
        let parent = try EntityTree.translated([.compound(fields)], by: SIMD3(2, 0, 0), dataVersion: 3955, scope: .structureIn(dimension))[0]
        XCTAssertEqual(parent["Passengers"]?.items.first?["Brain"]?["memories"]?["minecraft:home"]?["value"]?["pos"], .ints([3, 2, 3]))
    }

    func testRotationMirrorAndNativeContainersKeepTheReferenceFrame() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 8), palette: [.air], indices: Array(repeating: 0, count: 512), objects: [],
            entities: [entity()], entityScope: .structureIn(dimension))
        XCTAssertEqual(try JSONDecoder().decode(BlockClipboard.self, from: JSONEncoder().encode(value)).anchorScope, value.anchorScope)
        for (index, example) in [
            (BlockTransform(axis: .y, mirror: false), NBT.ints([4, 2, 1])),
            (BlockTransform(axis: .x, mirror: true), NBT.ints([6, 2, 3])),
        ].enumerated() {
            let transformed = try value.transformed(example.0)
            XCTAssertEqual(transformed.anchorScope, value.anchorScope)
            for format in ["nbt", "snbt", "schem", "litematic"] {
                let file = folder.appendingPathComponent("structure-\(index)." + format)
                try StructureFormat.write(transformed, to: file)
                let saved = try StructureFormat.read(file)
                XCTAssertEqual(saved.anchorScope, value.anchorScope)
                for name in names {
                    XCTAssertEqual(saved.entities?.first?["Brain"]?["memories"]?["minecraft:" + name]?["value"]?["pos"], example.1)
                }
            }
        }
        XCTAssertEqual(try JSONDecoder().decode(ObjectAnchors.Scope.self, from: Data(#""structure""#.utf8)), .structure)
        XCTAssertEqual(try JSONDecoder().decode(ObjectAnchors.Scope.self, from: Data(#""entity""#.utf8)), .entity)
    }

    func testNativeNumericRepresentationsKeepTheirTypesAndIdentity() throws {
        let positions: [NBT] = [
            .ints([1, 2, 3]), .bytes(Data([1, 2, 3])), .longs([1, 2, 3]),
            .list(type: 1, [.byte(1), .byte(2), .byte(3)]),
            .list(type: 2, [.short(1), .short(2), .short(3)]),
            .list(type: 3, [.int(1), .int(2), .int(3)]),
            .list(type: 4, [.long(4_294_967_297), .long(2), .long(3)]),
            .list(type: 5, [.float(1.75), .float(2.75), .float(3.75)]),
            .list(type: 6, [.double(1.75), .double(2.75), .double(3.75)]),
            .list(type: 10, [.compound(["": .int(1)]), .compound(["": .double(2.75)]), .compound(["": .short(3)])]),
        ]
        for (index, position) in positions.enumerated() {
            let original = entity(position: position, aliases: index == 0)
            XCTAssertEqual(
                try EntityTree.translated([original], by: .zero, dataVersion: 3955, scope: .structureIn(dimension))[0]["Brain"], original["Brain"])
            let moved = try EntityTree.translated([original], by: SIMD3(10, 0, 0), dataVersion: 3955, scope: .structureIn(dimension))[0]
            let changed = try XCTUnwrap(moved["Brain"]?["memories"]?[index == 0 ? "home" : "minecraft:home"]?["value"]?["pos"])
            XCTAssertEqual(changed.tag, position.tag)
            if case .list(let type, _) = position, case .list(let changedType, _) = changed { XCTAssertEqual(type, changedType) }
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_BRAIN_PROBE"] {
                try NBTWriter.encode(moved).write(to: URL(fileURLWithPath: directory).appendingPathComponent("vector-\(index).nbt"))
            }
        }
        XCTAssertEqual(NBT.float(-1.75).javaNumberInt, -1)
        XCTAssertEqual(NBT.long(4_294_967_297).javaNumberInt, 1)
        for position in [NBT.bytes(Data([1, 2, 3])), .ints([1, 2])] {
            XCTAssertThrowsError(
                try EntityTree.translated(
                    [entity(position: position)], by: SIMD3(127, 0, 0), dataVersion: 3955, scope: .structureIn(dimension)))
        }
    }

    private func entity(position: NBT = .ints([1, 2, 3]), externalJob: Bool = false, aliases: Bool = false) -> NBT {
        var memories = NBTCompound()
        for name in names {
            memories[aliases ? name : "minecraft:" + name] = .compound([
                "value": .compound([
                    "pos": position, "dimension": .string(externalJob && name == "job_site" ? "minecraft:the_nether" : aliases ? "overworld" : dimension),
                    "Foreign": .short(123),
                ]), "ttl": .long(999),
            ])
        }
        memories["minecraft:last_slept"] = .compound(["value": .long(1200)])
        if externalJob { memories["foreign:home"] = .compound(["value": .compound(["pos": position, "dimension": .string(dimension)])]) }
        return .compound([
            "id": .string(aliases ? "villager" : "minecraft:villager"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(1.5), .double(2), .double(3.5)]),
            "Brain": .compound(["memories": .compound(memories)]),
            "Foreign": .compound(["pos": .ints([1, 2, 3]), "dimension": .string(dimension), "Exact": .long(9_007_199_254_740_993)]),
        ])
    }
}
