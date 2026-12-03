import Concurrency
import Document
import Formats
import Foundation
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Batch

final class BatchGenerationPreservationTests: XCTestCase {
    func testGroundAndDomeCaptureWholeOnceAndPartialContextSeparately() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.nbt")
        let output = folder.appendingPathComponent("output.nbt")
        try StructureFormat.write(value(), to: input)
        let source = try StructureSource(file: input)
        let document = DocumentContent(world: input, structure: source, context: DocumentPersistence.structure(source)).document
        let pool = WorkPool(name: "Batch generation capture test", count: 1)

        for (command, contextX) in [("generate-ground", 7), ("generate-dome", 10)] {
            for partial in [false, true] {
                let request = try BatchRequest(arguments(command, input: input, output: output, selected: partial))
                let selection = request.selection ?? source.bounds
                var reads: [BlockSelection] = []
                let edit = try await NativeBatch.prepareGeneration(request, selection: selection, structureBounds: source.bounds, using: pool) { region in
                    reads.append(region)
                    return try await document.readSelection(region)
                }
                let context = BlockSelection(.zero, .init(x: contextX, y: 1, z: 1))
                XCTAssertEqual(reads, partial ? [selection, context] : [source.bounds], command)
                XCTAssertGreaterThan(try XCTUnwrap(edit.clipboard).indices.count, selection.volume)
            }
        }
    }

    func testOversizedBatchGenerationRefusesBeforeCapturing() async throws {
        let request = try BatchRequest(["generate-ground", "--input", "source.nbt", "--output", "output.nbt"])
        let bounds = BlockSelection(.zero, .init(x: 127, y: 31, z: 127))
        var reads = 0
        do {
            _ = try await NativeBatch.prepareGeneration(request, selection: bounds, structureBounds: bounds, using: .inventory) { _ in
                reads += 1
                throw WorldError.invalid("Unexpected generation capture")
            }
            XCTFail("Generation accepted a context over its cell limit")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("2,097,152"), error.localizedDescription)
        }
        XCTAssertEqual(reads, 0)
    }

    func testGroundAndDomeRejectAnOmittedSurfaceCellAndGrowThroughKnownAir() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for generator in StructureGenerator.allCases {
            let fixture = try SparseGenerationFixture(generator)
            let command = generator == .ground ? "generate-ground" : "generate-dome"
            for omitted in [true, false] {
                let input = folder.appendingPathComponent("source-\(command)-\(omitted).nbt")
                let output = folder.appendingPathComponent("output-\(command)-\(omitted).nbt")
                try StructureFormat.write(fixture.value(omittingTarget: omitted), to: input)
                let original = try Data(contentsOf: input)
                let p = fixture.selection.lower
                var arguments = [
                    command, "--input", input.path, "--output", output.path, "--selection", "\(p.x),\(p.y),\(p.z):\(p.x),\(p.y),\(p.z)",
                    "--seed", String(fixture.seed), "--depth", String(fixture.profile.depth), "--rim", String(fixture.profile.rim),
                    "--clearance", String(fixture.profile.clearance),
                ]
                if generator == .ground { arguments += ["--bulge", String(fixture.profile.bulge), "--soil", String(fixture.profile.soil)] }
                if omitted {
                    do {
                        _ = try await NativeBatch.run(BatchRequest(arguments))
                        XCTFail("Generation accepted an unknown surface cell")
                    } catch {
                        XCTAssertTrue(error.localizedDescription.contains("unknown surroundings"), error.localizedDescription)
                    }
                    XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                } else {
                    _ = try await NativeBatch.run(BatchRequest(arguments))
                    let saved = try StructureFormat.read(output)
                    XCTAssertGreaterThan(saved.indices.count, fixture.bounds.volume)
                    let gold = try XCTUnwrap(saved.palette.firstIndex { $0.name == "minecraft:gold_block" })
                    let index = try XCTUnwrap(saved.indices.firstIndex(of: UInt32(gold)))
                    let position = StructureGeneration.position(index, size: saved.size)
                    XCTAssertEqual(saved.state(position + (fixture.target - p)), fixture.material)
                }
                XCTAssertEqual(try Data(contentsOf: input), original)
            }
        }
    }

    func testGroundAndDomeKeepWholeStructuresAcrossFormatsAndSelections() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in ["nbt", "snbt", "schem", "litematic"] {
            let input = folder.appendingPathComponent("source." + format)
            try StructureFormat.write(value(emptyType: format == "snbt" ? 0 : 4), to: input)
            let source = try StructureSource(file: input)
            guard case .compound(var root) = StructureFormat.fullRoot(source.root, blocks: source.blocks) else { return XCTFail("Invalid fixture") }
            root["ForeignRoot"] = .long(9_007_199_254_740_993)
            try StructureFormat.writeRoot(.compound(root), to: input)
            for command in ["generate-ground", "generate-dome"] {
                for selected in [false, true] {
                    try await check(
                        command, input: input, output: folder.appendingPathComponent("\(command)-\(selected)." + format), selected: selected)
                }
            }
        }
    }

    func testNamedLitematicGenerationKeepsTheOtherRegionAndExternalOwners() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var other = value()
        other.entities = [entity(10, x: -12.25, y: 1)]
        let root: NBT = .compound([
            "Version": .int(6), "MinecraftDataVersion": .int(3955), "ForeignRoot": .long(9_007_199_254_740_993),
            "Regions": .compound([
                "A_house": try region(value(), x: 32),
                "Z_other": try region(other, x: -17),
            ]),
        ])
        let input = folder.appendingPathComponent("source.litematic")
        try StructureFormat.writeRoot(root, to: input)
        for command in ["generate-ground", "generate-dome"] {
            let output = folder.appendingPathComponent(command + ".litematic")
            try await check(command, input: input, output: output, selected: true, region: "A_house")
            let saved = try StructureSource(file: output)
            XCTAssertEqual(saved.root["Regions"]?["Z_other"], root["Regions"]?["Z_other"])
            XCTAssertEqual(saved.root["Regions"]?["A_house"]?["ForeignRegion"], root["Regions"]?["A_house"]?["ForeignRegion"])
        }
    }

    func testWorldFillStillExportsOnlyItsSelectionWithoutWritingTheWorld() async throws {
        let fixture = try PlayerSaveScenario(nested: false)
        defer { fixture.remove() }
        let world = fixture.world
        let input = world.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: input)
        let level = world.appendingPathComponent("level.dat")
        let levelBytes = try Data(contentsOf: level)
        let alias = world.appendingPathComponent("world.nbt")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: world)
        for (index, input) in [world, alias, level].enumerated() {
            let output = world.appendingPathComponent("result-\(index).nbt")
            _ = try await NativeBatch.run(
                BatchRequest(["fill", "--input", input.path, "--output", output.path, "--selection", "7,4,7:7,4,7", "--block", "dirt"]))
            let saved = try StructureFormat.read(output)
            XCTAssertEqual(saved.size, SIMD3(repeating: 1))
            XCTAssertEqual(saved.state(.zero)?.name, "minecraft:dirt")
        }
        XCTAssertEqual(try Data(contentsOf: input), before)
        XCTAssertEqual(try Data(contentsOf: level), levelBytes)
    }

    private func check(_ command: String, input: URL, output: URL, selected: Bool, region: String? = nil) async throws {
        let source = try StructureSource(file: input, region: region)
        let bytes = try Data(contentsOf: input)
        let report = try await NativeBatch.run(BatchRequest(arguments(command, input: input, output: output, selected: selected, region: region)))
        let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any])
        XCTAssertEqual(result["warnings"] as? [String], [])
        let saved = try StructureSource(file: output, region: region)
        let before = try XCTUnwrap(source.clipboard.objects.first)
        let after = try XCTUnwrap(saved.clipboard.objects.first)
        let offset = after.position - before.position
        XCTAssertNotEqual(offset, .zero, "Generation must exercise a shifted output frame")
        XCTAssertGreaterThan(saved.clipboard.indices.count, source.clipboard.indices.count)
        XCTAssertEqual(saved.root["ForeignRoot"], source.root["ForeignRoot"])
        XCTAssertEqual(after.data["Foreign"], before.data["Foreign"])
        XCTAssertEqual(after.data["Items"], before.data["Items"])
        var unchanged = [BlockPosition.zero, .init(x: 1, y: 1, z: 1), .init(x: 15, y: 0, z: 0)]
        if !selected {
            for y in 0..<2 {
                for z in 0..<2 {
                    for x in 0..<2 { unchanged.append(.init(x: x, y: y, z: z)) }
                }
            }
        }
        for point in unchanged {
            XCTAssertEqual(
                saved.clipboard.state(point + offset), source.clipboard.state(point), "\(command) \(input.pathExtension) selected=\(selected) at \(point)")
        }
        let roots = saved.clipboard.entities ?? []
        XCTAssertEqual(roots.count, source.clipboard.entities?.count)
        let restored = try roots.map { try originalCoordinates($0, offset: offset) }
        XCTAssertEqual(try indexed(restored), try indexed(source.clipboard.entities ?? []))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    private func arguments(_ command: String, input: URL, output: URL, selected: Bool, region: String? = nil) -> [String] {
        var arguments = [command, "--input", input.path, "--output", output.path, "--seed", "17", "--depth", "4", "--rim", "0", "--clearance", "1"]
        if command == "generate-ground" { arguments += ["--bulge", "0", "--soil", "1"] }
        if selected { arguments += ["--selection", "0,0,0:0,0,0"] }
        if let region { arguments += ["--region", region] }
        return arguments
    }

    private func originalCoordinates(_ root: NBT, offset: BlockPosition) throws -> NBT {
        guard case .compound(var fields) = root, case .list(let type, var position)? = fields["Pos"], position.count == 3 else {
            throw WorldError.invalid("Missing fixture position")
        }
        let delta = [offset.x, offset.y, offset.z]
        for index in 0..<3 {
            guard case .double(let value) = position[index] else { throw WorldError.invalid("Unexpected fixture coordinate type") }
            position[index] = .double(value - Double(delta[index]))
        }
        fields["Pos"] = .list(type: type, position)
        if let children = fields["Passengers"] {
            fields["Passengers"] = .list(type: 10, try children.items.map { try originalCoordinates($0, offset: offset) })
        }
        return .compound(fields)
    }

    private func indexed(_ roots: [NBT]) throws -> [Int: NBT] {
        var result: [Int: NBT] = [:]
        for root in roots {
            guard let marker = root["Marker"]?.integer, result[marker] == nil else { throw WorldError.invalid("Missing or duplicated fixture root") }
            result[marker] = root
        }
        return result
    }

    private func value(emptyType: UInt8 = 4) -> BlockClipboard {
        let child = entity(2, x: -50.28125, y: 1.75, emptyType: emptyType)
        var roots = [entity(1, x: -50.28125, y: 1, emptyType: emptyType)]
        if case .compound(var parent) = roots[0] {
            parent["Passengers"] = .list(type: 10, [child])
            roots[0] = .compound(parent)
        }
        roots += [
            entity(3, x: 17.5, y: 1, emptyType: emptyType), entity(4, x: 0.5, y: 30.25, emptyType: emptyType), entity(5, x: 0.5, y: 1, emptyType: emptyType),
        ]
        if case .compound(var anonymous) = entity(6, x: -70.125, y: 7, emptyType: emptyType) {
            anonymous["UUID"] = nil
            roots.append(.compound(anonymous))
        }
        let size = SIMD3(16, 2, 2)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<2 {
            for z in 0..<2 {
                for x in 0..<2 { indices[x + z * size.x + y * size.x * size.z] = 1 }
            }
        }
        indices[15] = 1
        indices[1 + size.x + size.x * size.z] = 2
        let point = BlockPosition(x: 1, y: 1, z: 1)
        return BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [.air, .init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:chest", properties: [:])], indices: indices,
            objects: [
                BlockEntity(
                    position: point,
                    data: .compound([
                        "id": .string("minecraft:chest"), "Foreign": .long(9_007_199_254_740_993),
                        "Items": .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64)])]),
                    ])
                ).moved(to: point)
            ], entities: roots)
    }

    private func entity(_ marker: Int32, x: Double, y: Double, emptyType: UInt8 = 4) -> NBT {
        .compound([
            "id": .string("minecraft:ocelot"), "UUID": .ints([0, 0, 0, marker]), "Marker": .int(marker),
            "Pos": .list(type: 6, [.double(x), .double(y), .double(0.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: emptyType, []),
        ])
    }

    private func region(_ value: BlockClipboard, x: Int32) throws -> NBT {
        let root = try LitematicFormat.root(value)
        guard case .compound(var fields)? = root["Regions"]?["Selection"] else { throw WorldError.invalid("Missing fixture region") }
        fields["Position"] = .compound(["x": .int(x), "y": .int(0), "z": .int(0)])
        fields["ForeignRegion"] = .long(9_007_199_254_740_993)
        return .compound(fields)
    }

    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
