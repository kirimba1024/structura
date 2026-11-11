import Document
import Formats
import Foundation
import Minecraft
import Voxel
import WorldFiles
import WorldModel

package struct OracleBlockEdit: Codable, Sendable {
    package let lower: [Int]
    package let upper: [Int]
    package let block: String
    package let paint: Bool

    func validate(columns: [[Int]]) throws {
        guard lower.count == 3, upper.count == 3,
            zip(lower, upper).allSatisfy({ $0 <= $1 }),
            WorldLimits.contains(x: lower[0], y: lower[1], z: lower[2]),
            WorldLimits.contains(x: upper[0], y: upper[1], z: upper[2]),
            lower[1] >= -64, upper[1] <= 319,
            zip(lower, upper).allSatisfy({ $1 - $0 < 32 }),
            !paint || lower == upper
        else { throw WorldError.invalid("Invalid bounded oracle block edit") }
        for x in floorDiv(lower[0], 16)...floorDiv(upper[0], 16) {
            for z in floorDiv(lower[2], 16)...floorDiv(upper[2], 16) {
                guard columns.contains([x, z]) else { throw WorldError.invalid("An oracle edit leaves the managed columns") }
            }
        }
        _ = try BlockCatalog.resolve(block)
    }
}

extension WorldOracle {
    static func editBlocks(_ world: URL, _ scenario: OracleScenario) async throws -> OracleSnapshot {
        guard FileManager.default.fileExists(atPath: world.appendingPathComponent(".structura-oracle-copy").path) else {
            throw WorldError.invalid("Edit requires a managed temporary oracle copy")
        }
        try scenario.validate()
        guard let edits = scenario.edits else { throw WorldError.invalid("The block oracle needs explicit bounded edits") }
        let backing = DocumentPersistence.world(world)
        let document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        let initial = await document.snapshot()
        for request in edits {
            let start = BlockPosition(x: request.lower[0], y: request.lower[1], z: request.lower[2])
            let end = BlockPosition(x: request.upper[0], y: request.upper[1], z: request.upper[2])
            let selection = BlockSelection(start, end)
            if request.paint {
                let choice = try SurfacePlacement.choice(request.block)
                let edit = RegionEdit(selection: selection, state: choice.state, pattern: BlockPattern(entries: [choice], seed: 0), cells: [start])
                let paired = try SurfacePlacement.addingPairs(to: edit) { point in
                    (-64...319).contains(point.y) && scenario.columns.contains([point.column.x, point.column.z])
                }
                let proposal = EditProposal.edit(paired, label: "Oracle Paint", brush: true)
                _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
            } else {
                _ = try await document.fill(selection, with: BlockCatalog.resolve(request.block), id: UUID())
            }
        }
        let accepted = await document.snapshot()
        let history = await document.history()
        for _ in history.entries { _ = try await document.undo(id: UUID()) }
        let undone = await document.snapshot()
        guard undone.stateDigest == initial.stateDigest else { throw WorldError.invalid("The block oracle Undo did not restore its input") }
        for _ in history.entries { _ = try await document.redo(id: UUID()) }
        let redone = await document.snapshot()
        guard redone.stateDigest == accepted.stateDigest else { throw WorldError.invalid("The block oracle Redo changed its result") }
        _ = try await document.save()
        let reopenedBacking = DocumentPersistence.world(world)
        let reopened = WorldDocument(world: world, persistence: reopenedBacking) { try reopenedBacking.source($0) }
        for pair in scenario.columns {
            let address = ColumnAddress(x: pair[0], z: pair[1])
            let before = try await document.column(address)
            let after = try await reopened.column(address)
            guard before?.sections == after?.sections, before?.blockEntities == after?.blockEntities else {
                throw WorldError.invalid("The block oracle reopened different blocks or block data")
            }
        }
        print("Oracle blocks passed: \(history.entries.count) edits, Undo, Redo, Save and reopen")
        return try snapshot(world, scenario)
    }
}
