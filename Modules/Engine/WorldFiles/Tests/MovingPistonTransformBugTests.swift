import Document
import Formats
import Foundation
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class MovingPistonTransformBugTests: XCTestCase {
    func testQuarterTurnSavesAlignedPistonHeadAndPushedLogInEveryNativeFormat() async throws {
        for ext in ["nbt", "schem", "litematic"] {
            try await check(ext: ext, name: ext, transform: BlockTransform(axis: .y, mirror: false), facing: "south", axis: "z")
        }
    }

    func testMirrorSavesThePistonHeadFacingTheMirroredBase() async throws {
        try await check(ext: "nbt", name: "mirror", transform: BlockTransform(axis: .x, mirror: true), facing: "west", axis: "x")
    }

    func testUntransformedNativeCopyPreservesBothMotionStates() async throws {
        try await check(ext: "nbt", name: "baseline", transform: nil, facing: "east", axis: "x")
    }

    func testVerticalTurnsAndRemainingMirrorsKeepBothMotionStatesAligned() async throws {
        for (axis, mirror) in [(BlockAxis.x, false), (.z, false), (.y, true), (.z, true)] {
            let transform = BlockTransform(axis: axis, mirror: mirror)
            let direction = transform.direction(.east)
            let logAxis = direction == .up || direction == .down ? "y" : direction == .north || direction == .south ? "z" : "x"
            try await check(ext: "nbt", name: axis.rawValue + (mirror ? "-mirror" : "-rotate"), transform: transform, facing: direction.rawValue, axis: logAxis)
        }
    }

    func testMalformedOrUnsupportedCarriedStateRefusesBeforePlacement() throws {
        let original = try Self.machine()
        let allowed = try Self.allowed()
        XCTAssertEqual(try original.supportedRotationAxes(allowed: allowed), Set(BlockAxis.allCases))
        let object = original.objects[0]
        func containing(_ data: NBT) -> BlockClipboard {
            var objects = original.objects
            objects[0] = BlockEntity(position: object.position, data: data)
            return BlockClipboard(
                dataVersion: original.dataVersion, size: original.size, palette: original.palette, indices: original.indices, objects: objects,
                entities: original.entities, entityScope: original.anchorScope)
        }
        guard case .compound(var fields) = object.data else { return XCTFail("Missing piston data") }
        fields["blockState"] = .string("invalid")
        let invalid = NBT.compound(fields)
        var malformed = containing(invalid)
        XCTAssertThrowsError(try malformed.transformed(BlockTransform(axis: .y, mirror: false), allowed: allowed))
        XCTAssertTrue(try malformed.supportedRotationAxes(allowed: allowed).isEmpty)
        let carried: NBT = .compound([
            "Name": .string("minecraft:oak_stairs"), "Properties": .compound(["facing": .string("east"), "half": .string("bottom")]),
        ])
        let unsupported = try NBTPath("blockState").replacing(in: object.data, with: carried)
        malformed = containing(unsupported)
        XCTAssertThrowsError(try malformed.transformed(BlockTransform(axis: .z, mirror: false), allowed: allowed))
        XCTAssertFalse(try malformed.supportedRotationAxes(allowed: allowed).contains(.z))
        let foreign = try NBTPath("id").replacing(in: invalid, with: .string("foreign:piston"))
        let moved = try BlockTransform(axis: .y, mirror: false).blockEntity(BlockEntity(position: object.position, data: foreign), size: original.size)
        XCTAssertEqual(moved.data["blockState"], .string("invalid"))
    }

    private func check(ext: String, name: String, transform: BlockTransform?, facing: String, axis: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-moving-piston-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("machine." + ext)
        let original = try Self.machine()
        try StructureFormat.write(original, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let captured = try await document.copy(SelectionRequest(selection: source.bounds), id: UUID())
        let placed = try transform.map { try captured.value.transformed($0, allowed: Self.allowed()) } ?? captured.value
        let plan = PlacementPlan(clipboard: placed, origin: source.bounds.lower, source: captured)
        _ = try await document.edit(plan.edits(), label: "Transform existing piston mechanism", id: UUID())
        _ = try await document.save(destination: backing)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        let saved = try StructureSource(file: file).clipboard
        XCTAssertEqual(saved.size, SIMD3(3, 3, 3))
        XCTAssertEqual(saved.objects.count, 2)
        XCTAssertEqual(saved.dataVersion, 3955)
        let basePoint = transform?.point(BlockPosition(x: 0, y: 1, z: 1), size: original.size) ?? BlockPosition(x: 0, y: 1, z: 1)
        XCTAssertEqual(saved.state(basePoint)?.name, "minecraft:piston")
        XCTAssertEqual(saved.state(basePoint)?.properties["facing"], facing)
        XCTAssertEqual(saved.state(basePoint)?.properties["extended"], "true")
        let expectedOrdinal = try XCTUnwrap(BlockDirection(rawValue: facing)).minecraftOrdinal
        for object in saved.objects {
            let state = try XCTUnwrap(saved.state(object.position))
            XCTAssertEqual(state.name, "minecraft:moving_piston")
            XCTAssertEqual(state.properties["facing"], facing)
            XCTAssertEqual(object.data["id"], .string("minecraft:piston"))
            XCTAssertEqual(object.data["facing"]?.integer, expectedOrdinal)
            XCTAssertEqual(object.data["progress"], .float(0.5))
            XCTAssertEqual(object.data["extending"], .byte(1))
            XCTAssertEqual(object.data["foreign"], Self.foreign)
            let carried = try XCTUnwrap(object.data["blockState"])
            let head = carried["Name"]?.text == "minecraft:piston_head"
            XCTAssertEqual(carried["Name"]?.text, head ? "minecraft:piston_head" : "minecraft:oak_log")
            XCTAssertEqual(object.data["source"], .byte(head ? 1 : 0))
            if let output = ProcessInfo.processInfo.environment["STRUCTURA_PISTON_PROBE"] {
                let input: NBT = .compound(["state": Self.blockState(state), "data": object.data])
                try NBTWriter.encode(input).write(to: URL(fileURLWithPath: output).appendingPathComponent(name + (head ? "-head.nbt" : "-log.nbt")))
            }
            print(
                "MOVING_PISTON case=\(name) head=\(head) palette_facing=\(facing) data_facing=\(expectedOrdinal) carried=\(try SNBT.encode(carried)) dirty=\(status.isDirty)"
            )
            if head {
                XCTAssertEqual(carried["Properties"]?["facing"], .string(facing), name + " piston head must stay aligned with its transformed base")
            } else {
                XCTAssertEqual(carried["Properties"]?["axis"], .string(axis), name + " pushed log must rotate with the mechanism")
            }
        }
    }

    private static let foreign: NBT = .compound([
        "blockState": .compound(["Name": .string("minecraft:oak_log"), "Properties": .compound(["axis": .string("x")])]),
        "long": .long(9_007_199_254_740_993), "empty": .list(type: 4, []),
    ])

    private static func blockState(_ state: BlockState) -> NBT {
        .compound(["Name": .string(state.name), "Properties": .compound(NBTCompound(state.properties.mapValues { NBT.string($0) }))])
    }

    private static func allowed() throws -> [String: [String: Set<String>]] {
        try BlockCatalog.shared.get().blocks.mapValues { $0.properties.mapValues { Set($0) } }
    }

    private static func machine() throws -> BlockClipboard {
        let base = try BlockCatalog.resolve("piston[extended=true,facing=east]")
        let moving = try BlockCatalog.resolve("moving_piston[facing=east,type=normal]")
        let head = try BlockCatalog.resolve("piston_head[facing=east,short=false,type=normal]")
        let log = try BlockCatalog.resolve("oak_log[axis=x]")
        var indices = [UInt32](repeating: 0, count: 27)
        indices[0 + 1 * 3 + 1 * 9] = 1
        indices[1 + 1 * 3 + 1 * 9] = 2
        indices[2 + 1 * 3 + 1 * 9] = 2
        let objects = [head, log].enumerated().map { index, state in
            let point = BlockPosition(x: index + 1, y: 1, z: 1)
            return BlockEntity(
                position: point,
                data: .compound([
                    "id": .string("minecraft:piston"), "blockState": blockState(state), "facing": .int(5),
                    "progress": .float(0.5), "extending": .byte(1), "source": .byte(index == 0 ? 1 : 0), "foreign": foreign,
                ])
            ).moved(to: point)
        }
        return BlockClipboard(dataVersion: 3955, size: SIMD3(3, 3, 3), palette: [.air, base, moving], indices: indices, objects: objects)
    }
}
