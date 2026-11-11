import Document
import Foundation
import WorldFiles
import WorldModel

extension WorldOracle {
    static func editSequence(_ world: URL, _ scenario: OracleScenario) async throws -> OracleSnapshot {
        guard FileManager.default.fileExists(atPath: world.appendingPathComponent(".structura-oracle-copy").path) else {
            throw WorldError.invalid("Edit requires a managed temporary oracle copy")
        }
        try scenario.validate()
        guard scenario.columns == [[31, 0], [32, 0], [31, 1], [32, 1]], scenario.block == [510, 64, 4], scenario.offset == [16, 0, 0] else {
            throw WorldError.invalid("The twenty-edit oracle requires its bounded region-boundary scenario")
        }
        let original = try snapshot(world, scenario)
        let transfer = try entityTransfer(world, scenario, tag: scenario.parentTag)
        let backing = DocumentPersistence.world(world)
        let document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        let initial = await document.snapshot()
        let fills: [(BlockPosition, BlockPosition, String)] = [
            (.init(x: 510, y: 14, z: 8), .init(x: 513, y: 17, z: 11), "minecraft:stone"),
            (.init(x: 511, y: 15, z: 9), .init(x: 512, y: 16, z: 10), "minecraft:water[level=0]"),
            (.init(x: 510, y: 14, z: 4), .init(x: 513, y: 14, z: 6), "minecraft:stone"),
            (.init(x: 511, y: 15, z: 4), .init(x: 511, y: 15, z: 4), "minecraft:oak_door[facing=east,half=lower,hinge=left,open=false,powered=false]"),
            (.init(x: 511, y: 16, z: 4), .init(x: 511, y: 16, z: 4), "minecraft:oak_door[facing=east,half=upper,hinge=left,open=false,powered=false]"),
            (.init(x: 511, y: 15, z: 6), .init(x: 511, y: 15, z: 6), "minecraft:red_bed[facing=east,occupied=false,part=foot]"),
            (.init(x: 512, y: 15, z: 6), .init(x: 512, y: 15, z: 6), "minecraft:red_bed[facing=east,occupied=false,part=head]"),
            (.init(x: 510, y: 64, z: 4), .init(x: 510, y: 64, z: 4), "minecraft:glass"),
            (.init(x: 510, y: 15, z: 14), .init(x: 513, y: 16, z: 14), "minecraft:stone"),
        ]
        for (start, end, state) in fills {
            _ = try await document.fill(BlockSelection(start, end), with: BlockState(identifier: state), id: UUID())
        }
        let states = ["minecraft:stone", "minecraft:glass", "minecraft:gold_block"]
        for index in 0..<8 {
            let point = BlockPosition(x: 510 + index % 4, y: 15 + index / 4, z: 15)
            _ = try await document.fill(BlockSelection(point, point), with: BlockState(identifier: states[index % states.count]), id: UUID())
        }
        try await updateInventory(document, count: 7)
        _ = try await document.edit(transfer.edits(), label: "Oracle move", id: UUID())
        try await updateInventory(document, count: 9)
        let accepted = await document.snapshot()
        let history = await document.history()
        guard history.entries.count == 20, history.cursor == 20 else { throw WorldError.invalid("The oracle did not accept exactly twenty edits") }
        for _ in 0..<20 { _ = try await document.undo(id: UUID()) }
        let undone = await document.snapshot()
        guard undone.stateDigest == initial.stateDigest else { throw WorldError.invalid("Twenty Undo operations did not restore the original document") }
        for _ in 0..<20 { _ = try await document.redo(id: UUID()) }
        let redone = await document.snapshot()
        let unsaved = try snapshot(world, scenario)
        guard redone.stateDigest == accepted.stateDigest, unsaved.entities == original.entities,
            unsaved.block == original.block, unsaved.blockEntities == original.blockEntities
        else { throw WorldError.invalid("Redo changed the accepted result or an edit wrote to disk before Save") }
        _ = try await document.save()
        let result = try snapshot(world, scenario)
        guard Set(result.entities.map(\.uuid)) == Set(original.entities.map(\.uuid)), result.block == "minecraft:glass" else {
            throw WorldError.invalid("The twenty-edit Save lost an entity or the tracked block")
        }
        let reopenedBacking = DocumentPersistence.world(world)
        let reopened = WorldDocument(world: world, persistence: reopenedBacking) { try reopenedBacking.source($0) }
        let selection = BlockSelection(.init(x: 510, y: 14, z: 2), .init(x: 513, y: 64, z: 15))
        let saved = try await document.readSelection(selection)
        let loaded = try await reopened.readSelection(selection)
        guard saved.dataVersion == loaded.dataVersion, saved.size == loaded.size, saved.objects == loaded.objects,
            (0..<saved.size.y).allSatisfy({ y in
                (0..<saved.size.z).allSatisfy { z in
                    (0..<saved.size.x).allSatisfy { x in saved.state(.init(x: x, y: y, z: z)) == loaded.state(.init(x: x, y: y, z: z)) }
                }
            })
        else { throw WorldError.invalid("The reopened document differs from its accepted Save") }
        print("Oracle sequence passed: 20 accepted edits, 20 Undo, 20 Redo, Save and independent reopen")
        return result
    }

    private static func updateInventory(_ document: WorldDocument, count: Int) async throws {
        let point = BlockPosition(x: 510, y: 64, z: 2)
        let selection = BlockSelection(point, point)
        let clipboard = try await document.readSelection(selection)
        guard let object = clipboard.objects.first else { throw WorldError.invalid("The sequence chest is missing") }
        let data = try InventoryEditing.update(object.data, slot: 0, item: "minecraft:stone", count: count, dataVersion: clipboard.dataVersion)
        let value = BlockClipboard(
            dataVersion: clipboard.dataVersion, size: clipboard.size, palette: clipboard.palette, indices: clipboard.indices,
            objects: [BlockEntity(position: object.position, data: data)])
        _ = try await document.edit([.init(selection: selection, state: .air, clipboard: value)], label: "Oracle inventory", id: UUID())
    }
}
