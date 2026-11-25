import DataEditing
import Document
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class EntityInventoryVersionTests: XCTestCase {
    func testInventoryUsesItsOwnHeaderForQuantityAndSavedHistory() async throws {
        for version in [3700, 3955] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let node: NBT = .compound([
                "id": .string("minecraft:chest_minecart"), "UUID": .ints([0, 0, 0, 77]),
                "Pos": .list(type: 6, [.double(1.5), .double(2), .double(1.5)]),
                "Motion": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 5, [.float(0), .float(0)]),
                "Items": .list(type: 10, []), "Foreign": .long(9_007_199_254_740_993), "ForeignEmpty": .list(type: 4, []),
            ])
            let original: NBT = .compound([
                "DataVersion": .int(Int32(version)), "Position": .ints([0, 0]), "Entities": .list(type: 10, [node]),
            ])
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(original)], to: fixture.world.appendingPathComponent("entities"))
            let document = fixture.document()
            let column = try await document.column(SaveWorldFixture.first)
            let selected = try XCTUnwrap(column?.entities.first)
            XCTAssertEqual(selected.dataVersion, version)
            let point = try EntityTree.block(selected.data)
            let request = SelectionRequest(selection: BlockSelection(point, point), entity: selected)
            let captured = try await document.readEntities(request)
            XCTAssertEqual(captured.dataVersion, version)
            let draft = NBT.compound(["Entities": .list(type: 10, [selected.data])])
            let baseline = try SNBT.encode(draft)
            var text = baseline
            let path: [NBTPath.Component] = [.key("Entities"), .index(0)]
            let inputs = InventoryInputSession()
            let editor = inputs.editor(key: "Items", path: path, dataVersion: captured.dataVersion)
            let grid = try InventoryGridData(document: draft, key: "Items", path: path, player: false, equipment: false, dataVersion: captured.dataVersion)
            editor.reconcile(entries: grid.entries, owner: grid.owner)
            editor.choose(0, entries: grid.entries)
            editor.item = "minecraft:diamond"
            editor.countText = "64"
            try await inputs.acceptAll(current: { text }, accept: { text = $0 })
            let proposal = try EntityNBTEdit(original: captured, request: request, text: text, baseline: baseline, remove: false).proposal
            _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try fixture.root(folder: "entities")
                XCTAssertEqual(saved["DataVersion"], .int(Int32(version)))
                let entity = try XCTUnwrap(saved["Entities"]?.items.first)
                XCTAssertEqual(entity["UUID"], node["UUID"])
                XCTAssertEqual(entity["Foreign"], node["Foreign"])
                XCTAssertEqual(entity["ForeignEmpty"], node["ForeignEmpty"])
                if phase == 1 {
                    XCTAssertEqual(entity["Items"], .list(type: 10, []))
                } else {
                    let count = entity["Items"]?.items.first?[version >= 3837 ? "count" : "Count"]
                    XCTAssertEqual(count, version >= 3837 ? .int(64) : .byte(64))
                }
                if phase == 2, let folder = ProcessInfo.processInfo.environment["STRUCTURA_ENTITY_VERSION_INPUTS"] {
                    let output = URL(fileURLWithPath: folder).appendingPathComponent("inventory-v\(version).snbt")
                    try SNBT.encode(saved).write(to: output, atomically: true, encoding: .utf8)
                }
            }
        }
    }
}
