import Darwin
import Document
import Formats
import Foundation
import Minecraft
import WorldFiles
import WorldModel

package struct OracleScenario: Codable, Sendable {
    package let columns: [[Int]]
    package let block: [Int]
    package let parentTag: String
    package let offset: [Double]
    package let reciprocalTag: String?
    package let edits: [OracleBlockEdit]?

    package init(columns: [[Int]], block: [Int], parentTag: String, offset: [Double], reciprocalTag: String? = nil, edits: [OracleBlockEdit]? = nil) {
        self.columns = columns
        self.block = block
        self.parentTag = parentTag
        self.offset = offset
        self.reciprocalTag = reciprocalTag
        self.edits = edits
    }

    package func validate() throws {
        guard (1...4).contains(columns.count), columns.allSatisfy({ $0.count == 2 && $0.allSatisfy { Double($0).magnitude < 2_000_000 } }),
            Set(columns).count == columns.count, block.count == 3, block.allSatisfy({ Double($0).magnitude < WorldLimits.serializedMagnitudeExclusive }),
            offset.count == 3, !parentTag.isEmpty, offset.allSatisfy({ $0.isFinite && $0.magnitude < WorldLimits.serializedMagnitudeExclusive }),
            reciprocalTag.map({ !$0.isEmpty && $0 != parentTag }) ?? true
        else {
            throw WorldError.invalid("Invalid bounded oracle scenario")
        }
        if let edits {
            guard (1...128).contains(edits.count) else { throw WorldError.invalid("The oracle accepts 1 to 128 block edits") }
            for edit in edits { try edit.validate(columns: columns) }
        }
    }
}

package struct OracleSnapshot: Codable, Sendable {
    package struct Entity: Codable, Equatable, Sendable {
        package let uuid: String
        package let column: [Int]
        package let parent: String?
        package let type: String
    }
    package let entities: [Entity]
    package let blockEntities: [BlockEntity]
    package let block: String
    package let properties: [String: String]
}

package enum WorldOracle {
    package static func snapshot(_ world: URL, _ scenario: OracleScenario) throws -> OracleSnapshot {
        try scenario.validate()
        let reader = AnvilReader(world: world)
        var entities: [OracleSnapshot.Entity] = []
        var objects: [BlockEntity] = []
        for pair in scenario.columns {
            let address = ColumnAddress(x: pair[0], z: pair[1])
            guard let source = try reader.documentSource(address) else { throw WorldError.invalid("An oracle column is missing") }
            guard (source.column.quarantined ?? []).isEmpty else { throw WorldError.invalid("The oracle world contains quarantined records") }
            objects += source.column.blockEntities
            var parents: [String: String] = [:]
            for entity in source.column.entities {
                guard let id = EntityIdentity(entity.data) else { continue }
                for child in entity.data["Passengers"]?.items ?? [] {
                    if let childID = EntityIdentity(child) { parents[childID.uuid.uuidString] = id.uuid.uuidString }
                }
            }
            for entity in source.column.entities {
                guard let id = EntityIdentity(entity.data) else { throw WorldError.invalid("An oracle entity has no UUID") }
                entities.append(.init(uuid: id.uuid.uuidString, column: pair, parent: parents[id.uuid.uuidString], type: entity.id))
            }
        }
        guard Set(entities.map(\.uuid)).count == entities.count else { throw WorldError.invalid("The oracle world contains duplicate UUIDs") }
        let point = BlockPosition(x: scenario.block[0], y: scenario.block[1], z: scenario.block[2])
        guard scenario.columns.contains([point.column.x, point.column.z]), let column = try reader.read(point.column),
            let page = column.sections[point.section]
        else { throw WorldError.invalid("The oracle block is unavailable") }
        let state = page.state(point.x & 15, point.y & 15, point.z & 15)
        return .init(
            entities: entities.sorted { $0.uuid < $1.uuid },
            blockEntities: objects.sorted {
                ($0.position.x, $0.position.y, $0.position.z) < ($1.position.x, $1.position.y, $1.position.z)
            }, block: state.name, properties: state.properties)
    }

    package static func edit(_ world: URL, _ scenario: OracleScenario, movingEntity: Bool = true, saveStop: OracleSaveStop? = nil) async throws
        -> OracleSnapshot
    {
        let marker = world.appendingPathComponent(".structura-oracle-copy")
        guard FileManager.default.fileExists(atPath: marker.path) else { throw WorldError.invalid("Edit requires a managed temporary oracle copy") }
        let original = try snapshot(world, scenario)
        var transfers: [EntityTransformPlan] = []
        if movingEntity {
            transfers.append(try entityTransfer(world, scenario, tag: scenario.parentTag))
            if let tag = scenario.reciprocalTag { transfers.append(try entityTransfer(world, scenario, tag: tag, reverse: true)) }
        }
        let point = BlockPosition(x: scenario.block[0], y: scenario.block[1], z: scenario.block[2])
        let persistence = DocumentPersistence.world(world)
        let backing: any DocumentBacking
        if let saveStop { backing = OracleSaveBacking(backing: persistence, stop: saveStop) } else { backing = persistence }
        let document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        for transfer in transfers { _ = try await document.edit(transfer.edits(), label: "Oracle move", id: UUID()) }
        _ = try await document.save()
        let actual = try snapshot(world, scenario)
        guard Set(actual.entities.map(\.uuid)) == Set(original.entities.map(\.uuid)), actual.block == "minecraft:glass" else {
            throw WorldError.invalid("Oracle editing lost an entity or did not save the block")
        }
        return actual
    }

    static func entityTransfer(_ world: URL, _ scenario: OracleScenario, tag: String, reverse: Bool = false) throws -> EntityTransformPlan {
        let reader = AnvilReader(world: world)
        let parents = try scenario.columns.flatMap { pair in
            try (reader.documentSource(ColumnAddress(x: pair[0], z: pair[1]))?.column.entities ?? [])
                .filter { $0.vehicle == nil && $0.data["Tags"]?.items.contains(.string(tag)) == true }
        }
        guard parents.count == 1, let parent = parents.first else { throw WorldError.invalid("The tagged parent must appear exactly once") }
        let shift = SIMD3(scenario.offset[0], scenario.offset[1], scenario.offset[2]) * (reverse ? -1.0 : 1.0)
        let moved = try WorldEntity.read(
            .list(type: 10, EntityTree.translated([parent.data], by: shift, dataVersion: parent.dataVersion)), dataVersion: parent.dataVersion)[0]
            .withVersion(parent.version)
        let target = ColumnAddress(x: Int(floor(moved.position.x / 16)), z: Int(floor(moved.position.z / 16)))
        guard scenario.columns.contains([target.x, target.z]) else { throw WorldError.invalid("The entity destination is outside the oracle columns") }
        return EntityTransformPlan(before: parent, after: moved, label: "Oracle move")
    }

    package static func verify(_ world: URL, _ scenario: OracleScenario, _ expected: OracleSnapshot) throws -> OracleSnapshot {
        let actual = try snapshot(world, scenario)
        guard actual.block == expected.block, actual.properties == expected.properties,
            actual.entities == expected.entities, actual.blockEntities == expected.blockEntities
        else {
            throw WorldError.invalid("Minecraft rewrite changed the expected block, UUIDs, passenger ownership or block entity NBT")
        }
        return actual
    }
}

@main struct OracleMain {
    static func main() async {
        do { try await run(Array(CommandLine.arguments.dropFirst())) } catch {
            FileHandle.standardError.write(Data(("Error: " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func run(_ args: [String]) async throws {
        guard let command = args.first, ["inspect", "edit", "edit-block", "edit-blocks", "edit-sequence", "verify", "edit-stop"].contains(command),
            args.count == (command == "edit-stop" ? 5 : 4)
        else {
            throw WorldError.invalid(
                "Usage: structura-world-oracle inspect|edit|edit-block|edit-blocks|edit-sequence|verify WORLD SCENARIO_JSON REPORT_JSON; edit-stop adds before|after:RELATIVE_FILE_OR_entities-exchange"
            )
        }
        let world = URL(fileURLWithPath: args[1])
        let scenarioURL = URL(fileURLWithPath: args[2])
        let report = URL(fileURLWithPath: args[3])
        let sourcePath = world.resolvingSymlinksInPath().standardizedFileURL.path
        let reportPath = report.resolvingSymlinksInPath().standardizedFileURL.path
        guard reportPath != sourcePath, !reportPath.hasPrefix(sourcePath + "/") else {
            throw WorldError.invalid("Oracle reports must be outside the input world")
        }
        let scenario = try JSONDecoder().decode(OracleScenario.self, from: Data(contentsOf: scenarioURL))
        let saveStop = command == "edit-stop" ? try OracleSaveStop(args[4], report: report) : nil
        let result: OracleSnapshot
        switch args[0] {
        case "edit-blocks": result = try await WorldOracle.editBlocks(world, scenario)
        case "edit-sequence": result = try await WorldOracle.editSequence(world, scenario)
        case "edit", "edit-block", "edit-stop":
            result = try await WorldOracle.edit(world, scenario, movingEntity: command == "edit" || command == "edit-stop", saveStop: saveStop)
        case "verify": result = try WorldOracle.verify(world, scenario, JSONDecoder().decode(OracleSnapshot.self, from: Data(contentsOf: report)))
        default: result = try WorldOracle.snapshot(world, scenario)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if args[0] != "verify" { try encoder.encode(result).write(to: report, options: .atomic) }
        print("Oracle \(args[0]) passed: \(result.entities.count) UUIDs, \(result.block)")
    }
}
