import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class InventoryNBTSaveTests: XCTestCase {
    private let point = BlockPosition(x: 2, y: 1, z: 2)

    func testDecoratedPotItemKeepsTheTypedDecorationsListInOlderStructures() async throws {
        for version in [3700, 3837, 3955] {
            let legacy = version == 3700
            let tags =
                NBT.list(type: 8, ["brick", "arms_up_pottery_sherd", "brewer_pottery_sherd", "skull_pottery_sherd"].map { .string("minecraft:" + $0) })
            let stack: NBT = .compound([
                "Slot": .byte(0), "id": .string("minecraft:decorated_pot"), legacy ? "Count" : "count": legacy ? .byte(1) : .int(1),
                legacy ? "tag" : "components": legacy
                    ? .compound(["BlockEntityTag": .compound(["sherds": tags, "test:foreign": SaveWorldFixture.typed])])
                    : .compound(["minecraft:pot_decorations": tags, "minecraft:custom_data": SaveWorldFixture.typed]),
            ])
            let original: NBT = .compound([
                "id": .string("minecraft:chest"), "x": .int(0), "y": .int(0), "z": .int(0), "Items": .list(type: 10, [stack]),
                "test:foreign": SaveWorldFixture.typed,
            ])
            let path = try NBTPath(legacy ? "Items[0].tag.BlockEntityTag.sherds" : "Items[0].components.minecraft:pot_decorations")
            let edited = try path.replacing(in: original, with: .list(type: 8, []))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent("pot-in-chest.nbt")
            let value = BlockClipboard(
                dataVersion: version, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:chest", properties: [:])], indices: [0],
                objects: [BlockEntity(position: .zero, data: original)])
            try StructureFormat.write(value, to: file)
            let source = try StructureSource(file: file)
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            let shown = try await document.readSelection(source.bounds)
            let proposal = try BlockNBTEdit(original: shown, point: .zero, text: SNBT.encode(edited), baseline: SNBT.encode(original), remove: false).proposal
            _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let reopened = try StructureFormat.read(file)
                XCTAssertEqual(reopened.dataVersion, version)
                XCTAssertEqual(reopened.objects.first?.data, phase == 1 ? original : edited)
            }
        }
    }

    func testReorderedContainerComponentKeepsTypedItemsThroughWorldSaveAndConflict() async throws {
        let first = containerItem("minecraft:iron_pickaxe", slot: 2, type: 4)
        let second = containerItem("minecraft:stone", slot: 7, type: 8)
        let changedItem = try NBTPath("item.count").replacing(in: second, with: .int(3))
        for component in ["minecraft:container", "container"] {
            let original: NBT = .compound([
                "Slot": .byte(0), "id": .string("minecraft:shulker_box"), "count": .int(1),
                "components": .compound([component: .list(type: 10, [first, second]), "minecraft:custom_data": SaveWorldFixture.typed]),
            ])
            let edited = try NBTPath("components.\(component)").replacing(in: original, with: .list(type: 10, [changedItem, first]))
            let externalPath = try NBTPath("components.\(component)[0].item.components.minecraft:custom_data.test:long")
            let external = try externalPath.replacing(in: original, with: .long(9_007_199_254_740_997))
            try await checkInventorySave(originalStack: original, editedStack: edited, externalStack: external)
        }
    }

    func testClearingContainerListsWithDuplicateSlotsChecksTheOriginalType() async throws {
        let first = containerItem("minecraft:stone", slot: 2, type: 4, list: [.long(42)])
        let firstWithStrings = containerItem("minecraft:stone", slot: 2, type: 8, list: [.string("Keep this")])
        let second = containerItem("minecraft:dirt", slot: 2, type: 8, list: [.string("Clear this")])
        let cleared = containerItem("minecraft:dirt", slot: 2, type: 8)
        let contents = try NBTPath("components.minecraft:container")
        let cases: [(NBT, String?)] = [(first, "unique slot"), (firstWithStrings, nil)]
        for (other, refusal) in cases {
            let original: NBT = .compound([
                "Slot": .byte(0), "id": .string("minecraft:shulker_box"), "count": .int(1),
                "components": .compound(["minecraft:container": .list(type: 10, [other, second])]),
            ])
            let edited = try contents.replacing(in: original, with: .list(type: 10, [cleared, other]))
            try await checkInventorySave(originalStack: original, editedStack: edited, expectedRefusal: refusal)
        }
    }

    func testCustomDataWithItemShapedRecordsKeepsItsTypesThroughWorldSave() async throws {
        let first = containerItem("minecraft:stone", slot: 2, type: 4)
        let second = containerItem("minecraft:dirt", slot: 2, type: 8)
        let record: NBT = .compound([
            "id": .string("test:saved_recipe"),
            "components": .compound(["minecraft:container": .list(type: 10, [first, second])]),
            "test:long": .long(9_007_199_254_740_995),
        ])
        for component in ["minecraft:custom_data", "custom_data"] {
            let original: NBT = .compound([
                "Slot": .byte(0), "id": .string("minecraft:stone"), "count": .int(1),
                "components": .compound([component: .compound(["test:records": .list(type: 10, [record])])]),
            ])
            let count = try NBTPath("components.\(component).test:records[0].components.minecraft:container[1].item.count")
            let edited = try count.replacing(in: original, with: .int(3))
            let externalPath = try NBTPath("components.\(component).test:records[0].test:long")
            let external = try externalPath.replacing(in: original, with: .long(9_007_199_254_740_997))
            try await checkInventorySave(originalStack: original, editedStack: edited, externalStack: external)
        }
    }

    func testRemovedChargedProjectileKeepsTheRemainingForeignNBTThroughWorldSave() async throws {
        let arrow = stack("minecraft:arrow", type: 4, marker: 9_007_199_254_740_993)
        let rocket = stack("minecraft:firework_rocket", type: 8, marker: 9_007_199_254_740_995)
        let original: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:crossbow"), "count": .int(1),
            "components": .compound(["minecraft:charged_projectiles": .list(type: 10, [arrow, rocket])]),
        ])
        let edited = try NBTPath("components.minecraft:charged_projectiles").replacing(in: original, with: .list(type: 10, [rocket]))
        try await checkInventorySave(originalStack: original, editedStack: edited)
    }

    func testRemovingALegacyChargedProjectileKeepsTypedDataThroughWorldSaveAndConflict() async throws {
        func projectile(_ id: String, type: UInt8, marker: Int64) -> NBT {
            .compound([
                "id": .string(id), "Count": .byte(1),
                "tag": .compound(["test:empty": .list(type: type, []), "test:long": .long(marker)]),
            ])
        }
        let arrow = projectile("minecraft:arrow", type: 4, marker: 9_007_199_254_740_993)
        let rocket = projectile("minecraft:firework_rocket", type: 8, marker: 9_007_199_254_740_995)
        let original: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:crossbow"), "Count": .byte(1),
            "tag": .compound(["Charged": .byte(1), "ChargedProjectiles": .list(type: 10, [arrow, rocket])]),
        ])
        let edited = try NBTPath("tag.ChargedProjectiles").replacing(in: original, with: .list(type: 10, [rocket]))
        let external = try NBTPath("tag.ChargedProjectiles[1].tag.test:long").replacing(in: original, with: .long(9_007_199_254_740_999))
        try await checkInventorySave(originalStack: original, editedStack: edited, externalStack: external, version: 3700)
    }

    func testRemovingAnItemFromABundleKeepsTheRemainingForeignNBTThroughWorldSaveAndConflict() async throws {
        let stone = stack("minecraft:stone", type: 4, marker: 9_007_199_254_740_993)
        let oak = stack("minecraft:oak_planks", type: 8, marker: 9_007_199_254_740_995)
        let original: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:bundle"), "count": .int(1),
            "components": .compound(["minecraft:bundle_contents": .list(type: 10, [stone, oak])]),
        ])
        let edited = try NBTPath("components.minecraft:bundle_contents").replacing(in: original, with: .list(type: 10, [oak]))
        let externalPath = try NBTPath("components.minecraft:bundle_contents[1].components.minecraft:custom_data.test:long")
        let external = try externalPath.replacing(in: original, with: .long(9_007_199_254_740_999))
        try await checkInventorySave(originalStack: original, editedStack: edited, externalStack: external)
    }

    func testClearingTheRemainingBundleItemListKeepsItsTypeThroughWorldSave() async throws {
        let stone = stack("minecraft:stone", type: 4, marker: 9_007_199_254_740_993, list: [.long(42)])
        let oak = stack("minecraft:oak_planks", type: 8, marker: 9_007_199_254_740_995, list: [.string("Old text")])
        let original: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:bundle"), "count": .int(1),
            "components": .compound(["minecraft:bundle_contents": .list(type: 10, [stone, oak])]),
        ])
        let payload = try NBTPath("components.minecraft:custom_data.test:empty")
        let cleared = try payload.replacing(in: oak, with: .list(type: 8, []))
        let edited = try NBTPath("components.minecraft:bundle_contents").replacing(in: original, with: .list(type: 10, [cleared]))
        try await checkInventorySave(originalStack: original, editedStack: edited)
    }

    func testAmbiguousBundleItemsCanSaveWhenTheirRequestedListTypesAreKnown() async throws {
        let first = stack("minecraft:stone", type: 8, marker: 9_007_199_254_740_993, list: [.string("First")])
        let second = stack("minecraft:stone", type: 8, marker: 9_007_199_254_740_995, list: [.string("Second")])
        let original: NBT = .compound([
            "Slot": .byte(0), "id": .string("minecraft:bundle"), "count": .int(1),
            "components": .compound(["minecraft:bundle_contents": .list(type: 10, [first, second])]),
        ])
        let contents = try NBTPath("components.minecraft:bundle_contents")
        let sharedType = stack("minecraft:stone", type: 8, marker: 9_007_199_254_740_997)
        let differentPath = try NBTPath("components.minecraft:custom_data").replacing(
            in: sharedType,
            with: .compound([
                "test:nested": .compound(["test:empty": .list(type: 0, [])]),
                "test:long": .long(9_007_199_254_740_997),
            ]))
        for remaining in [sharedType, differentPath] {
            let edited = try contents.replacing(in: original, with: .list(type: 10, [remaining]))
            try await checkInventorySave(originalStack: original, editedStack: edited)
        }
    }

    func testRemovingABeeFromAHiveKeepsTypedEntityDataThroughWorldSaveAndConflict() async throws {
        func hive(_ occupants: [NBT]) -> NBT {
            .compound([
                "Slot": .byte(0), "id": .string("minecraft:beehive"), "count": .int(1),
                "components": .compound(["minecraft:bees": .list(type: 10, occupants)]),
            ])
        }
        let first = beeOccupant(listType: 4, marker: 9_007_199_254_740_993)
        let second = beeOccupant(listType: 8, marker: 9_007_199_254_740_995)
        let external = beeOccupant(listType: 8, marker: 9_007_199_254_740_999)
        try await checkInventorySave(originalStack: hive([first, second]), editedStack: hive([second]), externalStack: hive([first, external]))
        let indistinguishable = beeOccupant(listType: 8, marker: 9_007_199_254_740_993)
        try await checkInventorySave(
            originalStack: hive([first, indistinguishable]), editedStack: hive([first]), expectedRefusal: "ambiguous changes to minecraft:bees")
    }

    func testRemovingABeeFromALegacyHiveItemKeepsTypedDataThroughWorldSaveAndConflict() async throws {
        for id in ["minecraft:beehive", "minecraft:bee_nest"] {
            func item(_ occupants: [NBT]) -> NBT {
                .compound([
                    "Slot": .byte(0), "id": .string(id), "Count": .byte(1),
                    "tag": .compound(["BlockEntityTag": .compound(["Bees": .list(type: 10, occupants)]), "test:item": SaveWorldFixture.typed]),
                ])
            }
            let first = beeOccupant(listType: 4, marker: 9_007_199_254_740_993, legacy: true)
            let second = beeOccupant(listType: 8, marker: 9_007_199_254_740_995, legacy: true)
            let external = beeOccupant(listType: 8, marker: 9_007_199_254_740_999, legacy: true)
            try await checkInventorySave(
                originalStack: item([first, second]), editedStack: item([second]), externalStack: item([first, external]), version: 3700)
        }
    }

    func testRemovingABeeFromAHiveBlockKeepsTypedDataThroughWorldSaveAndConflict() async throws {
        for (version, name) in [(3700, "bee_nest"), (3837, "beehive"), (3955, "bee_nest")] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let block = try BlockState(identifier: "minecraft:\(name)[facing=north,honey_level=0]")
            let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
            let hive = BlockEntity(position: .zero, data: defaults).moved(to: point).data
            let legacy = version == 3700
            let field = legacy ? "Bees" : "bees"
            XCTAssertEqual(hive["id"], .string("minecraft:beehive"))
            XCTAssertEqual(hive[field], .list(type: 0, []))
            let occupants = try NBTPath(field)
            let first = beeOccupant(listType: 4, marker: 9_007_199_254_740_993, legacy: legacy)
            let second = beeOccupant(listType: 8, marker: 9_007_199_254_740_995, legacy: legacy)
            let duplicate = beeOccupant(listType: 8, marker: 9_007_199_254_740_993, legacy: legacy)
            let external = beeOccupant(listType: 8, marker: 9_007_199_254_740_999, legacy: legacy)

            let chunk = try chunkWithBlock(fixture, state: block)

            let initial = try occupants.replacing(in: hive, with: .list(type: 10, [first, second]))
            let edited = try occupants.replacing(in: hive, with: .list(type: 10, [second]))
            let outside = try occupants.replacing(in: hive, with: .list(type: 10, [first, external]))
            try await checkBlockNBTSave(fixture, chunk: chunk, initial: initial, edited: edited, external: outside)

            let ambiguous = try occupants.replacing(in: hive, with: .list(type: 10, [first, duplicate]))
            let removed = try occupants.replacing(in: hive, with: .list(type: 10, [first]))
            try await checkBlockNBTSave(fixture, chunk: chunk, initial: ambiguous, edited: removed, expectedRefusal: "ambiguous changes to \(field)")
        }
    }

    func testStoredBeeEffectsKeepTheirTypesThroughWorldSave() async throws {
        let effects = reorderedEntityEffects()
        for (version, name) in [(3700, "bee_nest"), (3837, "beehive"), (3955, "bee_nest")] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let legacy = version == 3700
            let field = legacy ? "Bees" : "bees"
            let block = try BlockState(identifier: "minecraft:\(name)[facing=north,honey_level=0]")
            let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
            let hive = BlockEntity(position: .zero, data: defaults).moved(to: point).data
            let path = try NBTPath(field)
            let chunk = try chunkWithBlock(fixture, state: block)
            func occupants(_ effects: NBT) -> NBT {
                .list(type: 10, [beeOccupant(listType: 4, marker: 9_007_199_254_740_993, legacy: legacy, effects: effects)])
            }
            try await checkBlockNBTSave(
                fixture, chunk: chunk, initial: path.replacing(in: hive, with: occupants(effects.before)),
                edited: path.replacing(in: hive, with: occupants(effects.after)), external: path.replacing(in: hive, with: occupants(effects.external)))

            let component = version == 3837 ? "bees" : "minecraft:bees"
            func item(_ effects: NBT) -> NBT {
                var fields = NBTCompound(["Slot": .byte(0), "id": .string(legacy ? name : "minecraft:" + name)])
                if legacy {
                    fields["Count"] = .byte(1)
                    fields["tag"] = .compound(["BlockEntityTag": .compound([field: occupants(effects)])])
                } else {
                    fields["count"] = .int(1)
                    fields["components"] = .compound([component: occupants(effects)])
                }
                return .compound(fields)
            }
            try await checkInventorySave(
                originalStack: item(effects.before), editedStack: item(effects.after), externalStack: item(effects.external), version: version)
            let effectPath = legacy ? "Bees[0].EntityData.active_effects" : "minecraft:bees[0].entity_data.active_effects"
            try await checkInventorySave(
                originalStack: item(effects.ambiguous), editedStack: item(effects.remaining), version: version,
                expectedRefusal: "ambiguous changes to \(effectPath)")
        }
    }

    func testEditingAttributeModifierKeepsTypedDataThroughWorldSaveAndConflict() async throws {
        for version in [3837, 3955] {
            func modifier(_ attribute: String, identity: Int32, type: UInt8, marker: Int64) -> NBT {
                var fields = NBTCompound([
                    "type": .string(attribute), "amount": .double(2), "operation": .string("add_value"), "slot": .string("mainhand"),
                    "test:empty": .list(type: type, []), "test:long": .long(marker),
                ])
                if version == 3837 {
                    fields["uuid"] = .ints([1, 2, 3, identity])
                    fields["name"] = .string("Fixture modifier")
                } else {
                    fields["id"] = .string("test:modifier_\(identity)")
                }
                return .compound(fields)
            }
            func item(_ modifiers: [NBT]) -> NBT {
                .compound([
                    "Slot": .byte(0), "id": .string("minecraft:iron_sword"), "count": .int(1),
                    "components": .compound([
                        "minecraft:attribute_modifiers": .compound(["modifiers": .list(type: 10, modifiers), "show_in_tooltip": .byte(0)]),
                        "minecraft:custom_data": SaveWorldFixture.typed,
                    ]),
                ])
            }
            let damage = modifier("minecraft:generic.attack_damage", identity: 4, type: 4, marker: 9_007_199_254_740_993)
            let otherArmor = modifier("minecraft:generic.armor", identity: 5, type: 6, marker: 9_007_199_254_740_995)
            let armor = modifier("minecraft:generic.armor", identity: 4, type: 8, marker: 9_007_199_254_740_997)
            let original = item([damage, otherArmor, armor])
            let changed = try NBTPath("amount").replacing(in: armor, with: .double(4.5))
            let external = try NBTPath("test:long").replacing(in: armor, with: .long(9_007_199_254_740_999))
            try await checkInventorySave(
                originalStack: original, editedStack: item([changed]), externalStack: item([damage, otherArmor, external]), version: version)

            let ambiguous = try NBTPath("test:empty").replacing(in: armor, with: .list(type: 4, []))
            try await checkInventorySave(
                originalStack: item([ambiguous, armor]), editedStack: item([changed]), version: version,
                expectedRefusal: "ambiguous changes to minecraft:attribute_modifiers.modifiers")
        }
    }

    func testLegacyAttributeModifierKeepsItsTypedDataThroughWorldSaveAndConflict() async throws {
        func modifier(_ attribute: String, identity: Int32, amount: Double = 2, history: NBT, marker: Int64) -> NBT {
            .compound([
                "AttributeName": .string(attribute), "UUID": .ints([1, 2, 3, identity]),
                "Name": .string("Fixture modifier"), "Amount": .double(amount), "Operation": .int(0), "Slot": .string("mainhand"),
                "test:history": history, "test:long": .long(marker),
            ])
        }
        let field = "AttributeModifiers"
        let longHistory = NBT.list(type: 4, [.long(9_007_199_254_740_993)])
        let damage = modifier("minecraft:generic.attack_damage", identity: 4, history: longHistory, marker: 9_007_199_254_740_995)
        let otherArmor = modifier("minecraft:generic.armor", identity: 5, history: .list(type: 6, []), marker: 9_007_199_254_740_996)
        let armor = modifier("minecraft:generic.armor", identity: 4, history: .list(type: 8, [.string("Original")]), marker: 9_007_199_254_740_997)
        let changed = modifier("generic.armor", identity: 4, amount: 4.5, history: .list(type: 8, []), marker: 9_007_199_254_740_997)
        let external = try NBTPath("test:long").replacing(in: armor, with: .long(9_007_199_254_740_999))
        func sword(_ modifiers: [NBT]) -> NBT { legacyItem("minecraft:iron_sword", field: field, values: modifiers) }
        try await checkInventorySave(
            originalStack: sword([damage, otherArmor, armor]), editedStack: sword([changed]), externalStack: sword([damage, otherArmor, external]),
            version: 3700)

        let ambiguous = modifier("generic.armor", identity: 4, history: longHistory, marker: 9_007_199_254_740_995)
        try await checkInventorySave(
            originalStack: sword([ambiguous, armor]), editedStack: sword([changed]), version: 3700, expectedRefusal: "ambiguous changes to tag.\(field)")
    }

    func testLegacyEnchantmentsKeepTypedDataThroughWorldSaveAndConflict() async throws {
        func enchantment(_ id: String, level: Int16, history: NBT, marker: Int64) -> NBT {
            .compound(["id": .string(id), "lvl": .short(level), "test:history": history, "test:long": .long(marker)])
        }
        let longHistory = NBT.list(type: 4, [.long(9_007_199_254_740_993)])
        let sharpness = enchantment("minecraft:sharpness", level: 2, history: longHistory, marker: 9_007_199_254_740_995)
        let unbreaking = enchantment("minecraft:unbreaking", level: 2, history: .list(type: 8, [.string("Original")]), marker: 9_007_199_254_740_997)
        let changed = enchantment("unbreaking", level: 3, history: .list(type: 8, []), marker: 9_007_199_254_740_997)
        let external = try NBTPath("test:long").replacing(in: unbreaking, with: .long(9_007_199_254_740_999))
        let ambiguous = enchantment("unbreaking", level: 1, history: longHistory, marker: 9_007_199_254_740_995)
        for (id, field) in [("minecraft:iron_sword", "Enchantments"), ("minecraft:enchanted_book", "StoredEnchantments")] {
            func item(_ enchantments: [NBT]) -> NBT { legacyItem(id, field: field, values: enchantments) }
            try await checkInventorySave(
                originalStack: item([sharpness, unbreaking]), editedStack: item([changed]), externalStack: item([sharpness, external]), version: 3700)
            try await checkInventorySave(
                originalStack: item([ambiguous, unbreaking]), editedStack: item([changed]), version: 3700,
                expectedRefusal: "ambiguous changes to tag.\(field)")
        }
    }

    func testEditingPotionEffectsKeepsTypedDataThroughWorldSaveAndConflict() async throws {
        for version in [3700, 3837, 3955] {
            let legacy = version == 3700
            func effect(_ id: String, history: NBT, marker: Int64) -> NBT {
                .compound(["id": .string(id), "duration": .int(200), "test:history": history, "test:long": .long(marker)])
            }
            func potion(_ effects: [NBT]) -> NBT {
                let list = NBT.list(type: 10, effects)
                var item = NBTCompound(["Slot": .byte(0), "id": .string("minecraft:splash_potion")])
                if legacy {
                    item["Count"] = .byte(1)
                    item["tag"] = .compound(["Potion": .string("minecraft:water"), "custom_potion_effects": list, "test:foreign": SaveWorldFixture.typed])
                } else {
                    item["count"] = .int(1)
                    item["components"] = .compound([
                        "minecraft:potion_contents": .compound(["potion": .string("minecraft:water"), "custom_effects": list]),
                        "minecraft:custom_data": SaveWorldFixture.typed,
                    ])
                }
                return .compound(item)
            }

            let firstHistory = NBT.list(type: 4, [.long(9_007_199_254_740_993)])
            let first = effect("minecraft:speed", history: firstHistory, marker: 9_007_199_254_740_995)
            let second = effect("minecraft:poison", history: .list(type: 8, [.string("kept with the effect")]), marker: 9_007_199_254_740_997)
            let external = try NBTPath("test:long").replacing(in: second, with: .long(9_007_199_254_740_999))
            let cleared = try NBTPath("test:history").replacing(in: second, with: .list(type: 8, []))
            let edited = try NBTPath("duration").replacing(in: cleared, with: .int(80))
            try await checkInventorySave(
                originalStack: potion([first, second]), editedStack: potion([edited]), externalStack: potion([first, external]), version: version)

            let conflicting = effect("minecraft:poison", history: firstHistory, marker: 9_007_199_254_740_995)
            let field = legacy ? "tag.custom_potion_effects" : "minecraft:potion_contents.custom_effects"
            try await checkInventorySave(
                originalStack: potion([conflicting, second]), editedStack: potion([edited]), version: version,
                expectedRefusal: "ambiguous changes to \(field)")
        }
    }

    func testRemovingAFireworkExplosionPreservesTypedDataThroughWorldSaveAndConflict() async throws {
        for version in [3700, 3837, 3955] {
            let legacy = version == 3700
            func explosion(color: Int32, tag: UInt8, marker: Int64) -> NBT {
                var fields = NBTCompound(["test:history": .list(type: tag, []), "test:long": .long(marker)])
                if legacy {
                    fields["Type"] = .byte(0)
                    fields["Colors"] = .ints([color])
                } else {
                    fields["shape"] = .string("small_ball")
                    fields["colors"] = .ints([color])
                }
                return .compound(fields)
            }
            func rocket(_ explosions: [NBT]) -> NBT {
                let entries = NBT.list(type: 10, explosions)
                var item = NBTCompound(["Slot": .byte(0), "id": .string("minecraft:firework_rocket")])
                if legacy {
                    item["Count"] = .byte(1)
                    item["tag"] = .compound([
                        "Fireworks": .compound(["Flight": .byte(2), "Explosions": entries]), "test:foreign": SaveWorldFixture.typed,
                    ])
                } else {
                    item["count"] = .int(1)
                    item["components"] = .compound([
                        "minecraft:fireworks": .compound(["flight_duration": .int(2), "explosions": entries]),
                        "minecraft:custom_data": SaveWorldFixture.typed,
                    ])
                }
                return .compound(item)
            }

            let first = explosion(color: 0xff_0000, tag: 4, marker: 9_007_199_254_740_993)
            let second = explosion(color: 0x00_00ff, tag: 8, marker: 9_007_199_254_740_995)
            let external = try NBTPath("test:long").replacing(in: second, with: .long(9_007_199_254_740_997))
            try await checkInventorySave(
                originalStack: rocket([first, second]), editedStack: rocket([second]), externalStack: rocket([first, external]), version: version)

            let duplicate = try NBTPath("test:history").replacing(in: first, with: .list(type: 8, []))
            let field = legacy ? "tag.Fireworks.Explosions" : "minecraft:fireworks.explosions"
            try await checkInventorySave(
                originalStack: rocket([first, duplicate]), editedStack: rocket([first]), version: version,
                expectedRefusal: "ambiguous changes to \(field)")
        }
    }

    func testEditingFoodEffectsPreservesTypedNBTThroughWorldSaveAndConflict() async throws {
        enum Layout: String {
            case legacyStew = "tag.effects"
            case stew = "minecraft:suspicious_stew_effects"
            case food = "minecraft:food.effects"
        }
        let schemas: [(Int, Layout)] = [(3700, .legacyStew), (3837, .stew), (3837, .food), (3955, .stew), (3955, .food)]
        for (version, layout) in schemas {
            func effect(_ id: String, history: NBT, marker: Int64) -> NBT {
                let status = NBT.compound(["id": .string(id), "duration": .int(200), "test:history": history, "test:long": .long(marker)])
                if layout == .food { return .compound(["effect": status, "probability": .float(0.5)]) }
                return status
            }
            func item(_ effects: [NBT]) -> NBT {
                let list = NBT.list(type: 10, effects)
                var fields = NBTCompound(["Slot": .byte(0), "id": .string(layout == .food ? "minecraft:bread" : "minecraft:suspicious_stew")])
                switch layout {
                case .legacyStew:
                    fields["Count"] = .byte(1)
                    fields["tag"] = .compound(["effects": list, "test:foreign": SaveWorldFixture.typed])
                case .stew:
                    fields["count"] = .int(1)
                    fields["components"] = .compound([layout.rawValue: list, "minecraft:custom_data": SaveWorldFixture.typed])
                case .food:
                    fields["count"] = .int(1)
                    fields["components"] = .compound([
                        "minecraft:food": .compound(["nutrition": .int(5), "saturation": .float(6), "effects": list]),
                        "minecraft:custom_data": SaveWorldFixture.typed,
                    ])
                }
                return .compound(fields)
            }

            let longHistory = NBT.list(type: 4, [.long(9_007_199_254_740_993)])
            let first = effect("minecraft:poison", history: longHistory, marker: 9_007_199_254_740_995)
            let second = effect("minecraft:speed", history: .list(type: 8, [.string("Original value")]), marker: 9_007_199_254_740_997)
            let cleared = effect("speed", history: .list(type: 8, []), marker: 9_007_199_254_740_997)
            let edited =
                if layout == .food {
                    try NBTPath("probability").replacing(in: cleared, with: .float(0.75))
                } else {
                    try NBTPath("duration").replacing(in: cleared, with: .int(80))
                }
            let externalPath = try NBTPath(layout == .food ? "effect.test:long" : "test:long")
            let outside = try externalPath.replacing(in: second, with: .long(9_007_199_254_740_999))
            try await checkInventorySave(
                originalStack: item([first, second]), editedStack: item([edited]), externalStack: item([first, outside]), version: version)

            let competing = effect("speed", history: longHistory, marker: 9_007_199_254_740_995)
            try await checkInventorySave(
                originalStack: item([competing, second]), editedStack: item([edited]), version: version,
                expectedRefusal: "ambiguous changes to \(layout.rawValue)")
        }
    }

    func testRemovingABannerPatternPreservesTypesInItemsAndBlocksThroughWorldSave() async throws {
        for version in [3700, 3837, 3955] {
            let legacy = version == 3700
            func layer(color: String, legacyColor: Int32, tag: UInt8, marker: Int64) -> NBT {
                .compound([
                    legacy ? "Pattern" : "pattern": .string(legacy ? "bs" : "minecraft:stripe_bottom"),
                    legacy ? "Color" : "color": legacy ? .int(legacyColor) : .string(color),
                    "test:history": .list(type: tag, []), "test:long": .long(marker),
                ])
            }
            let red = layer(color: "red", legacyColor: 14, tag: 4, marker: 9_007_199_254_740_993)
            let blue = layer(color: "blue", legacyColor: 11, tag: 8, marker: 9_007_199_254_740_995)
            let external = try NBTPath("test:long").replacing(in: blue, with: .long(9_007_199_254_740_997))
            let duplicate = try NBTPath("test:history").replacing(in: red, with: .list(type: 8, []))

            for id in ["minecraft:red_banner", "minecraft:shield"] {
                let shield = id == "minecraft:shield"
                func item(_ layers: [NBT]) -> NBT {
                    let list = NBT.list(type: 10, layers)
                    var fields = NBTCompound(["Slot": .byte(0), "id": .string(id)])
                    if legacy {
                        var blockEntity = NBTCompound(["Patterns": list])
                        if shield { blockEntity["Base"] = .int(14) }
                        fields["Count"] = .byte(1)
                        fields["tag"] = .compound(["BlockEntityTag": .compound(blockEntity), "test:foreign": SaveWorldFixture.typed])
                    } else {
                        var components = NBTCompound(["minecraft:banner_patterns": list, "minecraft:custom_data": SaveWorldFixture.typed])
                        if shield { components["minecraft:base_color"] = .string("red") }
                        fields["count"] = .int(1)
                        fields["components"] = .compound(components)
                    }
                    return .compound(fields)
                }
                try await checkInventorySave(
                    originalStack: item([red, blue]), editedStack: item([blue]), externalStack: item([red, external]), version: version)
                let field = legacy ? "tag.BlockEntityTag.Patterns" : "minecraft:banner_patterns"
                try await checkInventorySave(
                    originalStack: item([red, duplicate]), editedStack: item([red]), version: version,
                    expectedRefusal: "ambiguous changes to \(field)")
            }

            for name in ["minecraft:red_banner[rotation=5]", "minecraft:blue_wall_banner[facing=north]"] {
                let fixture = try SaveWorldFixture(version: version)
                defer { fixture.remove() }
                let block = try BlockState(identifier: name)
                let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
                XCTAssertEqual(defaults["id"], .string("minecraft:banner"))
                let initial = try SaveWorldFixture.fields(BlockEntity(position: .zero, data: defaults).moved(to: point).data)
                let field = legacy ? "Patterns" : "patterns"
                func banner(_ layers: [NBT]) -> NBT {
                    var fields = initial
                    fields[field] = .list(type: 10, layers)
                    fields["test:foreign"] = SaveWorldFixture.typed
                    return .compound(fields)
                }
                let chunk = try chunkWithBlock(fixture, state: block)
                try await checkBlockNBTSave(fixture, chunk: chunk, initial: banner([red, blue]), edited: banner([blue]), external: banner([red, external]))
                try await checkBlockNBTSave(
                    fixture, chunk: chunk, initial: banner([red, duplicate]), edited: banner([red]), expectedRefusal: "ambiguous changes to \(field)")
            }
        }
    }

    func testRemovingAnItemBlockRulePreservesTypesThroughWorldSaveAndConflict() async throws {
        let components = [
            ("minecraft:can_break", "predicates", "minecraft:iron_pickaxe"),
            ("minecraft:can_place_on", "predicates", "minecraft:dirt"),
            ("minecraft:tool", "rules", "minecraft:iron_pickaxe"),
        ]
        for version in [3837, 3955] {
            for (component, key, id) in components {
                let tool = component == "minecraft:tool"
                let payload = tool ? "test:metadata" : "nbt"
                func rule(first: Bool, tag: UInt8, marker: Int64) -> NBT {
                    let typed = NBT.compound(["test:history": .list(type: tag, []), "test:long": .long(marker)])
                    if tool {
                        return .compound([
                            "blocks": .string("minecraft:stone"), "speed": .float(first ? 2 : 5),
                            "correct_for_drops": .byte(first ? 0 : 1), payload: typed,
                        ])
                    }
                    return .compound([
                        "blocks": .string("minecraft:chest"), "state": .compound(["facing": .string(first ? "north" : "east")]),
                        payload: typed,
                    ])
                }
                func item(_ rules: [NBT]) -> NBT {
                    var fields = NBTCompound([key: .list(type: 10, rules)])
                    if tool {
                        fields["default_mining_speed"] = .float(0.75)
                        fields["damage_per_block"] = .int(2)
                    } else {
                        fields["show_in_tooltip"] = .byte(0)
                    }
                    return .compound([
                        "Slot": .byte(0), "id": .string(id), "count": .int(1),
                        "components": .compound([component: .compound(fields), "minecraft:custom_data": SaveWorldFixture.typed]),
                    ])
                }

                let first = rule(first: true, tag: 4, marker: 9_007_199_254_740_993)
                let second = rule(first: false, tag: 8, marker: 9_007_199_254_740_995)
                let external = try NBTPath(payload + ".test:long").replacing(in: second, with: .long(9_007_199_254_740_997))
                try await checkInventorySave(
                    originalStack: item([first, second]), editedStack: item([second]), externalStack: item([first, external]), version: version)

                let duplicate = try NBTPath(payload + ".test:history").replacing(in: first, with: .list(type: 8, []))
                try await checkInventorySave(
                    originalStack: item([first, duplicate]), editedStack: item([first]), version: version,
                    expectedRefusal: "ambiguous changes to \(component).\(key)")
            }
        }
    }

    func testRemovingABookPagePreservesTypesThroughWorldSaveAndConflict() async throws {
        for version in [3837, 3955] {
            for written in [false, true] {
                let id = written ? "minecraft:written_book" : "minecraft:writable_book"
                let component = id + "_content"
                func page(_ text: String, tag: UInt8, marker: Int64) -> NBT {
                    let raw = written ? #"{"text":"\#(text)","bold":true}"# : text
                    let filtered = written ? #""Filtered \#(text)""# : "Filtered \(text)"
                    return .compound([
                        "raw": .string(raw), "filtered": .string(filtered),
                        "test:history": .list(type: tag, []), "test:long": .long(marker),
                    ])
                }
                func stack(_ pages: [NBT]) -> NBT {
                    var content = NBTCompound(["pages": .list(type: 10, pages)])
                    if written {
                        content["title"] = .compound(["raw": .string("Fixture")])
                        content["author"] = .string("Tester")
                        content["generation"] = .int(1)
                        content["resolved"] = .byte(1)
                    }
                    return .compound([
                        "Slot": .byte(0), "id": .string(id), "count": .int(1),
                        "components": .compound([
                            component: .compound(content), "minecraft:custom_data": SaveWorldFixture.typed,
                            "minecraft:custom_name": .string(#"{"text":"Notebook","italic":false}"#),
                            "minecraft:item_name": .string(#""Notebook""#),
                            "minecraft:lore": .list(type: 8, [.string(#"{"text":"Inventory fixture","color":"red"}"#)]),
                        ]),
                    ])
                }

                let first = page("First", tag: 4, marker: 9_007_199_254_740_993)
                let second = page("Second", tag: 8, marker: 9_007_199_254_740_995)
                let external = page("Second", tag: 8, marker: 9_007_199_254_740_997)
                try await checkInventorySave(
                    originalStack: stack([first, second]), editedStack: stack([second]), externalStack: stack([first, external]), version: version)

                let duplicate = page("First", tag: 8, marker: 9_007_199_254_740_993)
                try await checkInventorySave(
                    originalStack: stack([first, duplicate]), editedStack: stack([first]), version: version,
                    expectedRefusal: "ambiguous changes to \(component).pages")
            }
        }
    }

    func testRemovingAHeadProfilePropertyPreservesTypesThroughWorldSaveAndConflict() async throws {
        for version in [3700, 3837, 3955] {
            let legacy = version == 3700
            func property(_ value: String, tag: UInt8, marker: Int64) -> NBT {
                var fields = NBTCompound([
                    legacy ? "Value" : "value": .string(value), legacy ? "Signature" : "signature": .string("c2ln"),
                    "test:history": .list(type: tag, []), "test:long": .long(marker),
                ])
                if !legacy { fields["name"] = .string("textures") }
                return .compound(fields)
            }
            func profile(_ properties: [NBT]) -> NBT {
                let list = NBT.list(type: 10, properties)
                return .compound([
                    legacy ? "Name" : "name": .string("Fixture"), legacy ? "Id" : "id": .ints([1, 2, 3, 4]),
                    legacy ? "Properties" : "properties": legacy ? .compound(["textures": list]) : list,
                ])
            }
            func stack(_ properties: [NBT]) -> NBT {
                var fields = NBTCompound(["Slot": .byte(0), "id": .string("minecraft:player_head")])
                if legacy {
                    fields["Count"] = .byte(1)
                    fields["tag"] = .compound(["SkullOwner": profile(properties), "test:foreign": SaveWorldFixture.typed])
                } else {
                    fields["count"] = .int(1)
                    fields["components"] = .compound(["minecraft:profile": profile(properties), "minecraft:custom_data": SaveWorldFixture.typed])
                }
                return .compound(fields)
            }

            let first = property("Zmlyc3Q=", tag: 4, marker: 9_007_199_254_740_993)
            let second = property("c2Vjb25k", tag: 8, marker: 9_007_199_254_740_995)
            let external = property("c2Vjb25k", tag: 8, marker: 9_007_199_254_740_997)
            let duplicate = property("Zmlyc3Q=", tag: 8, marker: 9_007_199_254_740_993)
            let itemPath = legacy ? "tag.SkullOwner.Properties.textures" : "minecraft:profile.properties"
            try await checkInventorySave(
                originalStack: stack([first, second]), editedStack: stack([second]), externalStack: stack([first, external]), version: version)
            try await checkInventorySave(
                originalStack: stack([first, duplicate]), editedStack: stack([first]), version: version,
                expectedRefusal: "ambiguous changes to \(itemPath)")

            for name in ["minecraft:player_head[rotation=5]", "minecraft:player_wall_head[facing=north]"] {
                let fixture = try SaveWorldFixture(version: version)
                defer { fixture.remove() }
                let block = try BlockState(identifier: name)
                let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
                XCTAssertEqual(defaults["id"], .string("minecraft:skull"))
                let initial = try SaveWorldFixture.fields(BlockEntity(position: .zero, data: defaults).moved(to: point).data)
                func head(_ properties: [NBT]) -> NBT {
                    var fields = initial
                    fields[legacy ? "SkullOwner" : "profile"] = profile(properties)
                    fields["test:foreign"] = SaveWorldFixture.typed
                    return .compound(fields)
                }
                let chunk = try chunkWithBlock(fixture, state: block)
                let blockPath = legacy ? "SkullOwner.Properties.textures" : "profile.properties"
                try await checkBlockNBTSave(fixture, chunk: chunk, initial: head([first, second]), edited: head([second]), external: head([first, external]))
                try await checkBlockNBTSave(
                    fixture, chunk: chunk, initial: head([first, duplicate]), edited: head([first]), expectedRefusal: "ambiguous changes to \(blockPath)")
            }
        }
    }

    func testConsumeEffectsKeepTypedDataThroughStructureSaveAndConflict() async throws {
        let components = [
            (item: "minecraft:apple", name: "minecraft:consumable", key: "on_consume_effects"),
            (item: "minecraft:totem_of_undying", name: "minecraft:death_protection", key: "death_effects"),
        ]
        func chest(_ actions: [NBT]) -> NBT {
            let items = components.enumerated().map { slot, component in
                NBT.compound([
                    "Slot": .byte(Int8(slot)), "id": .string(component.item), "count": .int(1),
                    "components": .compound([
                        component.name: .compound([component.key: .list(type: 10, actions)]), "minecraft:custom_data": SaveWorldFixture.typed,
                    ]),
                ])
            }
            return .compound([
                "id": .string("minecraft:chest"), "x": .int(0), "y": .int(0), "z": .int(0),
                "Items": .list(type: 10, items), "test:foreign": SaveWorldFixture.typed,
            ])
        }
        func effect(_ id: String, duration: Int32, tag: UInt8, marker: Int64) -> NBT {
            .compound(["id": .string(id), "duration": .int(duration), "test:history": .list(type: tag, []), "test:long": .long(marker)])
        }
        func apply(_ effects: [NBT], chance: Float) -> NBT {
            .compound(["type": .string("minecraft:apply_effects"), "probability": .float(chance), "effects": .list(type: 10, effects)])
        }
        let sound = NBT.compound(["type": .string("minecraft:play_sound"), "sound": .string("minecraft:entity.generic.eat")])
        let first = effect("minecraft:speed", duration: 160, tag: 4, marker: 9_007_199_254_740_993)
        let second = effect("minecraft:regeneration", duration: 100, tag: 8, marker: 9_007_199_254_740_995)
        let changed = effect("minecraft:regeneration", duration: 180, tag: 8, marker: 9_007_199_254_740_995)
        let external = effect("minecraft:regeneration", duration: 100, tag: 8, marker: 9_007_199_254_740_997)
        let original = chest([apply([first, second], chance: 0.75), sound])
        let edited = chest([sound, apply([changed], chance: 0.5)])
        let outside = chest([apply([first, external], chance: 0.75), sound])
        for version in [4080, 5023] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent("effects.nbt")
            func write(_ data: NBT) throws {
                let value = BlockClipboard(
                    dataVersion: version, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:chest", properties: [:])], indices: [0],
                    objects: [BlockEntity(position: .zero, data: data)])
                try StructureFormat.write(value, to: file)
            }
            try write(original)
            let originalBytes = try Data(contentsOf: file)
            let source = try StructureSource(file: file)
            let backing = DocumentPersistence.structure(source)
            let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
            let shown = try await document.readSelection(source.bounds)
            XCTAssertEqual(shown.objects.first?.data, original)
            let command = try BlockNBTEdit(
                original: shown, point: .zero, text: SNBT.encode(edited), baseline: SNBT.encode(original), remove: false
            ).proposal
            _ = try await document.edit(command.validatedEdits(), label: command.label, id: UUID())
            XCTAssertEqual(try Data(contentsOf: file), originalBytes)

            try write(outside)
            let outsideBytes = try Data(contentsOf: file)
            do {
                _ = try await document.save()
                XCTFail("The external structure edit was overwritten")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription)
            }
            XCTAssertEqual(try Data(contentsOf: file), outsideBytes)
            let pending = await document.status()
            XCTAssertTrue(pending.isDirty)
            XCTAssertTrue(pending.canUndo)
            try originalBytes.write(to: file, options: .atomic)

            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let saved = try StructureSource(file: file).clipboard
                XCTAssertEqual(saved.dataVersion, version)
                XCTAssertEqual(saved.objects.first?.data, phase == 1 ? original : edited)
            }
        }
    }

    func testSpawnEggEffectsKeepTheirTypesThroughWorldSave() async throws {
        let effects = reorderedEntityEffects()
        let configurations: [(version: Int, component: String?)] = [(3700, nil), (3837, "minecraft:entity_data"), (3955, "entity_data")]
        for (version, component) in configurations {
            func egg(_ effects: NBT) -> NBT {
                let payload: NBT = .compound([
                    "id": .string("minecraft:zombie"), "active_effects": effects, "test:foreign": SaveWorldFixture.typed,
                ])
                var item = NBTCompound(["Slot": .byte(0), "id": .string("minecraft:zombie_spawn_egg")])
                if let component {
                    item["count"] = .int(1)
                    item["components"] = .compound([component: payload])
                } else {
                    item["Count"] = .byte(1)
                    item["tag"] = .compound(["EntityTag": payload])
                }
                return .compound(item)
            }
            try await checkInventorySave(
                originalStack: egg(effects.before), editedStack: egg(effects.after), externalStack: egg(effects.external), version: version)
            try await checkInventorySave(
                originalStack: egg(effects.ambiguous), editedStack: egg(effects.remaining), version: version,
                expectedRefusal: "ambiguous changes to active_effects")
        }
    }

    func testSpawnerPotentialsKeepTheirTypesInBlocksAndItemsThroughWorldSave() async throws {
        let first = spawnPotential("minecraft:zombie", health: 8, weight: 3, tag: 4, marker: 9_007_199_254_740_993)
        let second = spawnPotential("minecraft:zombie", health: 12, weight: 1, tag: 8, marker: 9_007_199_254_740_995)
        let skeleton = spawnPotential("minecraft:skeleton", health: 20, weight: 2, tag: 2, marker: 41)
        let changed = try NBTPath("weight").replacing(in: skeleton, with: .int(5))
        let external = try NBTPath("data.entity.test:long").replacing(in: second, with: .long(9_007_199_254_740_997))
        let duplicate = try NBTPath("data.entity.test:history").replacing(in: first, with: .list(type: 8, []))
        let before = [first, second, skeleton]
        let after = [changed, second]
        let outside = [first, external, skeleton]
        let block = try BlockCatalog.resolve("spawner")
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
            XCTAssertEqual(defaults["id"], .string("minecraft:mob_spawner"))
            let initial = try SaveWorldFixture.fields(BlockEntity(position: .zero, data: defaults).moved(to: point).data)
            let chunk = try chunkWithBlock(fixture, state: block)
            func spawner(_ entries: [NBT]) -> NBT {
                var fields = initial
                fields["SpawnPotentials"] = .list(type: 10, entries)
                fields["test:foreign"] = SaveWorldFixture.typed
                return .compound(fields)
            }
            try await checkBlockNBTSave(fixture, chunk: chunk, initial: spawner(before), edited: spawner(after), external: spawner(outside))
            try await checkBlockNBTSave(
                fixture, chunk: chunk, initial: spawner([first, duplicate]), edited: spawner([first]), expectedRefusal: "ambiguous changes to SpawnPotentials")

            let legacy = version == 3700
            func item(_ entries: [NBT]) -> NBT {
                var data = NBTCompound(["SpawnPotentials": .list(type: 10, entries), "test:foreign": SaveWorldFixture.typed])
                var fields = NBTCompound(["Slot": .byte(0), "id": .string("minecraft:spawner")])
                if legacy {
                    fields["Count"] = .byte(1)
                    fields["tag"] = .compound(["BlockEntityTag": .compound(data)])
                } else {
                    data["id"] = .string("minecraft:mob_spawner")
                    fields["count"] = .int(1)
                    fields["components"] = .compound(["minecraft:block_entity_data": .compound(data)])
                }
                return .compound(fields)
            }
            try await checkInventorySave(originalStack: item(before), editedStack: item(after), externalStack: item(outside), version: version)
            let itemPath = legacy ? "tag.BlockEntityTag.SpawnPotentials" : "SpawnPotentials"
            try await checkInventorySave(
                originalStack: item([first, duplicate]), editedStack: item([first]), version: version, expectedRefusal: "ambiguous changes to \(itemPath)")
        }
    }

    func testSpawnerEntityEffectsKeepTheirTypesThroughWorldSave() async throws {
        let effects = reorderedEntityEffects()
        let block = try BlockCatalog.resolve("spawner")
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
            let initial = try SaveWorldFixture.fields(BlockEntity(position: .zero, data: defaults).moved(to: point).data)
            let chunk = try chunkWithBlock(fixture, state: block)
            let legacy = version == 3700
            func spawner(_ baseline: NBTCompound, current: NBT, potential: NBT) -> NBT {
                var fields = baseline
                fields["SpawnData"] = spawnData("minecraft:zombie", effects: current)
                fields["SpawnPotentials"] = .list(type: 10, [weightedSpawn("minecraft:skeleton", effects: potential)])
                return .compound(fields)
            }
            try await checkBlockNBTSave(
                fixture, chunk: chunk, initial: spawner(initial, current: effects.before, potential: effects.before),
                edited: spawner(initial, current: effects.after, potential: effects.after),
                external: spawner(initial, current: effects.external, potential: effects.before))

            func item(current: NBT, potential: NBT) -> NBT {
                var blockData = NBTCompound()
                if !legacy { blockData["id"] = .string("minecraft:mob_spawner") }
                let payload = spawner(blockData, current: current, potential: potential)
                var fields = NBTCompound(["Slot": .byte(0), "id": .string("minecraft:spawner")])
                if legacy {
                    fields["Count"] = .byte(1)
                    fields["tag"] = .compound(["BlockEntityTag": payload])
                } else {
                    fields["count"] = .int(1)
                    fields["components"] = .compound(["minecraft:block_entity_data": payload])
                }
                return .compound(fields)
            }
            try await checkInventorySave(
                originalStack: item(current: effects.before, potential: effects.before),
                editedStack: item(current: effects.after, potential: effects.after),
                externalStack: item(current: effects.before, potential: effects.external), version: version)
            let prefix = legacy ? "tag.BlockEntityTag." : ""
            try await checkInventorySave(
                originalStack: item(current: effects.before, potential: effects.ambiguous),
                editedStack: item(current: effects.before, potential: effects.remaining), version: version,
                expectedRefusal: "ambiguous changes to \(prefix)SpawnPotentials[0].data.entity.active_effects")
        }
    }

    func testTrialSpawnerConfigurationsKeepSpawnAndLootTypesThroughWorldSave() async throws {
        let first = spawnPotential("minecraft:breeze", health: 30, weight: 2, tag: 4, marker: 9_007_199_254_740_993)
        let second = spawnPotential("minecraft:husk", health: 18, weight: 1, tag: 8, marker: 9_007_199_254_740_995)
        func table(_ name: String, weight: Int32, tag: UInt8, marker: Int64) -> NBT {
            .compound([
                "data": .string("minecraft:spawners/trial_chamber/" + name), "weight": .int(weight),
                "test:history": .list(type: tag, []), "test:long": .long(marker),
            ])
        }
        let key = table("key", weight: 2, tag: 4, marker: 9_007_199_254_740_993)
        let supplies = table("consumables", weight: 1, tag: 8, marker: 9_007_199_254_740_995)
        let revised = try NBTPath("weight").replacing(in: supplies, with: .int(4))
        let external = try NBTPath("test:long").replacing(in: supplies, with: .long(9_007_199_254_740_997))
        let ambiguousSpawn = try NBTPath("data.entity.test:history").replacing(in: first, with: .list(type: 8, []))
        let ambiguousLoot = try NBTPath("test:history").replacing(in: key, with: .list(type: 8, []))
        func configuration(_ spawns: [NBT], _ loot: [NBT]) -> NBT {
            .compound([
                "spawn_potentials": .list(type: 10, spawns), "loot_tables_to_eject": .list(type: 10, loot), "total_mobs": .float(6),
                "test:foreign": SaveWorldFixture.typed,
            ])
        }
        let version = 3955
        let fixture = try SaveWorldFixture(version: version)
        defer { fixture.remove() }
        let block = try BlockState(identifier: "minecraft:trial_spawner[ominous=false,trial_spawner_state=inactive]")
        let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
        XCTAssertEqual(defaults["id"], .string("minecraft:trial_spawner"))
        let initial = try SaveWorldFixture.fields(BlockEntity(position: .zero, data: defaults).moved(to: point).data)
        let chunk = try chunkWithBlock(fixture, state: block)
        for name in ["normal_config", "ominous_config"] {
            func spawner(_ spawns: [NBT], _ loot: [NBT]) -> NBT {
                var fields = initial
                fields[name] = configuration(spawns, loot)
                let sibling = name == "normal_config" ? "ominous_config" : "normal_config"
                fields[sibling] = configuration([first, second], [key, supplies])
                return .compound(fields)
            }
            try await checkBlockNBTSave(
                fixture, chunk: chunk, initial: spawner([first, second], [key, supplies]), edited: spawner([second], [revised]),
                external: spawner([first, second], [key, external]))
            try await checkBlockNBTSave(
                fixture, chunk: chunk, initial: spawner([first, ambiguousSpawn], [key]), edited: spawner([first], [key]),
                expectedRefusal: "ambiguous changes to \(name).spawn_potentials")
            try await checkBlockNBTSave(
                fixture, chunk: chunk, initial: spawner([first], [key, ambiguousLoot]), edited: spawner([first], [key]),
                expectedRefusal: "ambiguous changes to \(name).loot_tables_to_eject")
        }
    }

    func testTrialSpawnerEntityEffectsKeepTheirTypesThroughWorldSave() async throws {
        let effects = reorderedEntityEffects()
        let version = 3955
        let fixture = try SaveWorldFixture(version: version)
        defer { fixture.remove() }
        let block = try BlockState(identifier: "minecraft:trial_spawner[ominous=false,trial_spawner_state=inactive]")
        let defaults = try XCTUnwrap(JavaBlockEntityDefaults.data(for: block, dataVersion: version))
        let initial = try SaveWorldFixture.fields(BlockEntity(position: .zero, data: defaults).moved(to: point).data)
        let chunk = try chunkWithBlock(fixture, state: block)
        func configuration(_ id: String, effects: NBT) -> NBT {
            .compound(["spawn_potentials": .list(type: 10, [weightedSpawn(id, effects: effects)])])
        }
        func spawner(current: NBT, normal: NBT, ominous: NBT) -> NBT {
            var fields = initial
            fields["spawn_data"] = spawnData("minecraft:breeze", effects: current)
            fields["normal_config"] = configuration("minecraft:zombie", effects: normal)
            fields["ominous_config"] = configuration("minecraft:husk", effects: ominous)
            return .compound(fields)
        }
        try await checkBlockNBTSave(
            fixture, chunk: chunk, initial: spawner(current: effects.before, normal: effects.before, ominous: effects.before),
            edited: spawner(current: effects.after, normal: effects.after, ominous: effects.after),
            external: spawner(current: effects.before, normal: effects.external, ominous: effects.before))
        try await checkBlockNBTSave(
            fixture, chunk: chunk, initial: spawner(current: effects.before, normal: effects.before, ominous: effects.ambiguous),
            edited: spawner(current: effects.before, normal: effects.before, ominous: effects.remaining),
            expectedRefusal: "ambiguous changes to ominous_config.spawn_potentials[0].data.entity.active_effects")
    }

    func testMerchantOffersPreserveTypedTradeItemsThroughEntityRegionSave() async throws {
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let legacy = version == 3700
            func item(_ id: String, count: Int32, typed: NBT? = nil) -> NBT {
                var fields = NBTCompound(["id": .string("minecraft:" + id)])
                if legacy {
                    fields["Count"] = .byte(Int8(count))
                    fields["tag"] = typed
                } else {
                    fields["count"] = .int(count)
                    fields["components"] = typed.map { .compound(["minecraft:custom_data": $0]) }
                }
                return .compound(fields)
            }
            func offer(price: Int32, book: Bool = false, tag: UInt8, marker: Int64) -> NBT {
                let metadata = NBT.compound(["test:history": .list(type: tag, []), "test:long": .long(marker)])
                var fields = NBTCompound([
                    "buy": item("emerald", count: price, typed: metadata),
                    "sell": item(book ? "enchanted_book" : "apple", count: 1, typed: metadata),
                    "uses": .int(1), "maxUses": .int(12), "priceMultiplier": .float(0.25),
                ])
                if book {
                    fields["buyB"] = item("book", count: 1, typed: metadata)
                } else if legacy {
                    fields["buyB"] = item("air", count: 0)
                }
                return .compound(fields)
            }
            let first = offer(price: 2, tag: 4, marker: 9_007_199_254_740_993)
            let second = offer(price: 4, tag: 8, marker: 9_007_199_254_740_995)
            let book = offer(price: 3, book: true, tag: 2, marker: 41)
            let revised = offer(price: 7, book: true, tag: 2, marker: 41)
            let outside = offer(price: 4, tag: 8, marker: 9_007_199_254_740_997)
            let duplicate = offer(price: 2, tag: 8, marker: 9_007_199_254_740_993)

            for id in ["minecraft:villager", "minecraft:wandering_trader", "minecraft:zombie_villager"] {
                func merchant(_ recipes: [NBT]) -> NBT {
                    var fields = NBTCompound([
                        "id": .string(id), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(3.5), .double(2), .double(3.5)]),
                        "Offers": .compound(["Recipes": .list(type: 10, recipes), "test:offers": SaveWorldFixture.typed]),
                        "test:entity": SaveWorldFixture.typed,
                    ])
                    if id != "minecraft:wandering_trader" {
                        fields["VillagerData"] = .compound([
                            "type": .string("minecraft:plains"), "profession": .string("minecraft:librarian"), "level": .int(2),
                        ])
                    }
                    if id == "minecraft:zombie_villager" { fields["ConversionTime"] = .int(-1) }
                    return .compound(fields)
                }
                try await checkEntityNBTSave(
                    fixture, original: merchant([first, second, book]), edited: merchant([revised, second]), external: merchant([first, outside, book]))
                try await checkEntityNBTSave(
                    fixture, original: merchant([first, duplicate]), edited: merchant([first]), expectedRefusal: "ambiguous changes to Offers.Recipes")
            }
        }
    }

    func testEntityEffectsAndAttributeModifiersKeepTypesThroughSaveAndInTemplates() async throws {
        func effect(_ id: String, duration: Int32, tag: UInt8, marker: Int64) -> NBT {
            .compound(["id": .string(id), "duration": .int(duration), "test:history": .list(type: tag, []), "test:long": .long(marker)])
        }
        let first = effect("minecraft:slowness", duration: 80, tag: 4, marker: 9_007_199_254_740_993)
        let second = effect("minecraft:speed", duration: 100, tag: 8, marker: 9_007_199_254_740_995)
        let changed = effect("minecraft:speed", duration: 180, tag: 8, marker: 9_007_199_254_740_995)
        let outside = effect("minecraft:speed", duration: 100, tag: 8, marker: 9_007_199_254_740_997)
        let duplicateEffect = effect("minecraft:slowness", duration: 80, tag: 8, marker: 9_007_199_254_740_993)
        for version in [3700, 3837, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            let legacy = version < 3955
            let attributeKey = legacy ? "Attributes" : "attributes"
            let modifierKey = legacy ? "Modifiers" : "modifiers"
            func modifier(_ number: Int32, amount: Double, tag: UInt8) -> NBT {
                var fields = NBTCompound([
                    legacy ? "Amount" : "amount": .double(amount), "test:history": .list(type: tag, []),
                    "test:long": .long(9_007_199_254_740_993),
                ])
                if legacy {
                    fields["UUID"] = .ints([41, 42, 43, number])
                    fields["Name"] = .string("Fixture modifier \(number)")
                    fields["Operation"] = .int(0)
                } else {
                    fields["id"] = .string("test:modifier_\(number)")
                    fields["operation"] = .string("add_value")
                }
                return .compound(fields)
            }
            func attribute(_ name: String, base: Double, tag: UInt8, modifiers: [NBT]) -> NBT {
                .compound([
                    legacy ? "Name" : "id": .string(name), legacy ? "Base" : "base": .double(base),
                    modifierKey: .list(type: 10, modifiers), "test:history": .list(type: tag, []),
                ])
            }
            func mob(_ effects: [NBT], _ attributes: [NBT]) -> NBT {
                .compound([
                    "id": .string("minecraft:zombie"), "UUID": .ints([1, 2, 3, 4]), "Health": .float(18),
                    "Pos": .list(type: 6, [.double(3.5), .double(2), .double(3.5)]),
                    "active_effects": .list(type: 10, effects), attributeKey: .list(type: 10, attributes), "test:foreign": SaveWorldFixture.typed,
                ])
            }
            let firstModifier = modifier(1, amount: 1, tag: 4)
            let secondModifier = modifier(2, amount: 2, tag: 8)
            let moved = modifier(2, amount: 4, tag: 8)
            let duplicateModifier = modifier(1, amount: 1, tag: 8)
            let movement = attribute("minecraft:generic.movement_speed", base: 0.25, tag: 2, modifiers: [])
            let health = attribute("minecraft:generic.max_health", base: 20, tag: 4, modifiers: [firstModifier, secondModifier])
            let revised = attribute("minecraft:generic.max_health", base: 22, tag: 4, modifiers: [moved])
            let original = mob([first, second], [movement, health])
            let edited = mob([changed], [revised, movement])
            try await checkEntityNBTSave(fixture, original: original, edited: edited, external: mob([first, outside], [movement, health]))
            try await checkEntityNBTSave(
                fixture, original: mob([first, duplicateEffect], [movement]), edited: mob([first], [movement]),
                expectedRefusal: "ambiguous changes to active_effects")
            let ambiguous = attribute("minecraft:generic.max_health", base: 20, tag: 4, modifiers: [firstModifier, duplicateModifier])
            let unambiguous = attribute("minecraft:generic.max_health", base: 20, tag: 4, modifiers: [firstModifier])
            try await checkEntityNBTSave(
                fixture, original: mob([first], [ambiguous]), edited: mob([first], [unambiguous]),
                expectedRefusal: "ambiguous changes to \(attributeKey)[0].\(modifierKey)")

            let template = IndividualTemplate(kind: .entity, state: .air, text: try SNBT.encode(edited), dataVersion: version, baseline: original)
            let preview = try XCTUnwrap(template.clipboard().entities?.first)
            XCTAssertEqual(preview[attributeKey], edited[attributeKey])
            XCTAssertEqual(preview["active_effects"], edited["active_effects"])
        }
    }

    func testAmbiguousBlockInventoryRefusesBeforeApplyAndUnchangedItemsSurviveUndoRedoSave() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("inventory.nbt")
        let items: [NBT] = [
            .compound(["Slot": .byte(0), "id": .string("minecraft:stone"), "count": .int(1), "mod:\u{e9}": .list(type: 4, [])]),
            .compound(["Slot": .byte(0), "id": .string("minecraft:dirt"), "count": .int(1), "mod:e\u{301}": .list(type: 8, [])]),
        ]
        let data = NBT.compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, items), "CustomName": .string("Before")])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:chest", properties: [:])], indices: [0],
            objects: [BlockEntity(position: .zero, data: data)])
        try StructureFormat.write(value, to: file)
        let before = try Data(contentsOf: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let original = try await document.readSelection(source.bounds)
        let stored = try XCTUnwrap(original.objects.first?.data)
        let baseline = try SNBT.encode(stored)
        let reordered = try NBTPath("Items").replacing(in: stored, with: .list(type: 10, Array(items.reversed())))
        XCTAssertThrowsError(try BlockNBTEdit(original: original, point: .zero, text: SNBT.encode(reordered), baseline: baseline, remove: false)) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous inventory"))
        }
        let unchanged = try await document.readSelection(source.bounds)
        XCTAssertEqual(unchanged.objects, original.objects)
        let emptyHistory = await document.history()
        XCTAssertTrue(emptyHistory.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), before)
        let changed = try NBTPath("CustomName").replacing(in: stored, with: .string("After"))
        let command = try BlockNBTEdit(original: original, point: .zero, text: SNBT.encode(changed), baseline: baseline, remove: false).proposal
        _ = try await document.edit(command.validatedEdits(), label: command.label, id: UUID())
        XCTAssertEqual(try Data(contentsOf: file), before)
        for step in 0..<3 {
            if step == 1 { _ = try await document.undo(id: UUID()) }
            if step == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let reopened = try StructureSource(file: file)
            let saved = try XCTUnwrap(reopened.clipboard.objects.first?.data)
            XCTAssertEqual(saved["Items"], .list(type: 10, items))
            XCTAssertEqual(saved["CustomName"], .string(step == 1 ? "Before" : "After"))
        }
    }

    private func checkInventorySave(
        originalStack: NBT, editedStack: NBT, externalStack: NBT? = nil, version: Int = 3955, expectedRefusal: String? = nil
    ) async throws {
        let fixture = try SaveWorldFixture(version: version)
        defer { fixture.remove() }
        let itemsPath = try NBTPath("Items")
        let chunk = try SaveWorldFixture.fields(fixture.root())
        let chest = try XCTUnwrap(chunk["block_entities"]?.items.first)
        let initial = try itemsPath.replacing(in: chest, with: .list(type: 10, [originalStack]))
        let edited = try itemsPath.replacing(in: chest, with: .list(type: 10, [editedStack]))
        let external = try externalStack.map { try itemsPath.replacing(in: chest, with: .list(type: 10, [$0])) }
        try await checkBlockNBTSave(fixture, chunk: chunk, initial: initial, edited: edited, external: external, expectedRefusal: expectedRefusal)
    }

    private func chunkWithBlock(_ fixture: SaveWorldFixture, state: BlockState) throws -> NBTCompound {
        var chunk = try SaveWorldFixture.fields(fixture.root())
        var sections = try XCTUnwrap(chunk["sections"]?.items)
        var lower = try SaveWorldFixture.fields(XCTUnwrap(sections.first))
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        let palette = [BlockState(name: "minecraft:stone", properties: [:]), state]
        lower["block_states"] = AnvilWriter.blockStates(.init(y: 0, palette: palette, indices: indices))
        sections[0] = .compound(lower)
        chunk["sections"] = .list(type: 10, sections)
        return chunk
    }

    private func checkBlockNBTSave(
        _ fixture: SaveWorldFixture, chunk: NBTCompound, initial: NBT, edited: NBT, external: NBT? = nil, expectedRefusal: String? = nil
    ) async throws {
        let selection = BlockSelection(point, point)
        let region = fixture.world.appendingPathComponent("region")
        let file = region.appendingPathComponent("r.0.0.mca")
        var chunk = chunk
        chunk["block_entities"] = .list(type: 10, [initial])
        try AnvilWriter.write([point.column: NBTWriter.encode(.compound(chunk))], to: region)
        let originalBytes = try Data(contentsOf: file)

        let document = fixture.document()
        let original = try await document.readSelection(selection)
        XCTAssertEqual(original.objects.first.map { $0.moved(to: point).data }, initial)
        let prepare = {
            try BlockNBTEdit(
                original: original, point: self.point, text: SNBT.encode(edited), baseline: SNBT.encode(initial), remove: false
            ).proposal
        }
        if let expectedRefusal {
            XCTAssertThrowsError(try prepare()) {
                XCTAssertTrue($0.localizedDescription.contains(expectedRefusal))
            }
            let unchanged = try await document.readSelection(selection)
            XCTAssertEqual(unchanged.objects, original.objects)
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), originalBytes)
            return
        }
        let command = try prepare()
        _ = try await document.edit(command.validatedEdits(), label: command.label, id: UUID())
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)

        if let external {
            chunk["block_entities"] = .list(type: 10, [external])
            try AnvilWriter.write([point.column: NBTWriter.encode(.compound(chunk))], to: region)
            let externalBytes = try Data(contentsOf: file)
            do {
                _ = try await document.save()
                XCTFail("The external block NBT change was overwritten")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription)
            }
            XCTAssertEqual(try Data(contentsOf: file), externalBytes)
            let pending = await document.status()
            XCTAssertTrue(pending.isDirty)
            XCTAssertTrue(pending.canUndo)
            try originalBytes.write(to: file, options: .atomic)
        }

        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, edited)
        let reopened = try await fixture.document().readSelection(selection)
        XCTAssertEqual(reopened.objects.first.map { $0.moved(to: point).data }, edited)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, initial)
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try fixture.root()["block_entities"]?.items.first, edited)
    }

    private func checkEntityNBTSave(
        _ fixture: SaveWorldFixture, original: NBT, edited: NBT, external: NBT? = nil, expectedRefusal: String? = nil
    ) async throws {
        let region = fixture.world.appendingPathComponent("entities")
        let file = region.appendingPathComponent("r.0.0.mca")
        let terrain = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let terrainBefore = try Data(contentsOf: terrain)
        let root = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
        func envelope(_ entity: NBT) -> NBT {
            var fields = root
            fields["Entities"] = .list(type: 10, [entity])
            return .compound(fields)
        }
        func write(_ entity: NBT) throws {
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(envelope(entity))], to: region)
        }
        try write(original)
        let before = try Data(contentsOf: file)
        let request = SelectionRequest(selection: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)))
        let document = fixture.document()
        let captured = try await document.readEntities(request)
        XCTAssertEqual(captured.entities, [original])
        let prepare = {
            try EntityNBTEdit(
                original: captured, request: request, text: SNBT.encode(.compound(["Entities": .list(type: 10, [edited])])),
                baseline: SNBT.encode(.compound(["Entities": .list(type: 10, [original])])), remove: false
            ).proposal
        }
        if let expectedRefusal {
            XCTAssertThrowsError(try prepare()) { XCTAssertTrue($0.localizedDescription.contains(expectedRefusal)) }
            let unchanged = try await document.readEntities(request)
            XCTAssertEqual(unchanged.entities, [original])
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(try Data(contentsOf: terrain), terrainBefore)
            return
        }

        let command = try prepare()
        _ = try await document.edit(command.validatedEdits(), label: command.label, id: UUID())
        XCTAssertEqual(try Data(contentsOf: file), before)
        if let external {
            try write(external)
            let outside = try Data(contentsOf: file)
            do {
                _ = try await document.save()
                XCTFail("The external entity edit was overwritten")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription)
            }
            XCTAssertEqual(try Data(contentsOf: file), outside)
            XCTAssertEqual(try Data(contentsOf: terrain), terrainBefore)
            let pending = await document.status()
            XCTAssertTrue(pending.isDirty)
            XCTAssertTrue(pending.canUndo)
            try before.write(to: file, options: .atomic)
        }

        for phase in 0..<3 {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let expected = phase == 1 ? original : edited
            XCTAssertEqual(try fixture.root(folder: "entities"), envelope(expected))
            let reopened = try await fixture.document().readEntities(request)
            XCTAssertEqual(reopened.entities, [expected])
            XCTAssertEqual(try Data(contentsOf: terrain), terrainBefore)
        }
    }

    private func reorderedEntityEffects() -> (before: NBT, after: NBT, external: NBT, ambiguous: NBT, remaining: NBT) {
        func effect(_ id: String, duration: Int32, tag: UInt8) -> NBT {
            .compound(["id": .string(id), "duration": .int(duration), "test:history": .list(type: tag, [])])
        }
        let speed = effect("minecraft:speed", duration: 100, tag: 4)
        let resistance = effect("minecraft:resistance", duration: 80, tag: 8)
        let changedSpeed = effect("speed", duration: 110, tag: 4)
        let changedResistance = effect("resistance", duration: 90, tag: 8)
        let externalSpeed = effect("minecraft:speed", duration: 150, tag: 4)
        let duplicate = effect("minecraft:speed", duration: 100, tag: 8)
        return (
            before: .list(type: 10, [speed, resistance]), after: .list(type: 10, [changedResistance, changedSpeed]),
            external: .list(type: 10, [externalSpeed, resistance]), ambiguous: .list(type: 10, [speed, duplicate]),
            remaining: .list(type: 10, [changedSpeed])
        )
    }

    private func spawnData(_ id: String, effects: NBT) -> NBT {
        .compound(["entity": .compound(["id": .string(id), "active_effects": effects, "test:foreign": SaveWorldFixture.typed])])
    }

    private func weightedSpawn(_ id: String, effects: NBT) -> NBT {
        .compound(["data": spawnData(id, effects: effects), "weight": .int(1)])
    }

    private func spawnPotential(_ id: String, health: Float, weight: Int32, tag: UInt8, marker: Int64) -> NBT {
        .compound([
            "data": .compound([
                "entity": .compound([
                    "id": .string(id), "Health": .float(health), "test:history": .list(type: tag, []), "test:long": .long(marker),
                ])
            ]), "weight": .int(weight),
        ])
    }

    private func beeOccupant(listType: UInt8, marker: Int64, legacy: Bool = false, effects: NBT? = nil) -> NBT {
        let fields =
            legacy
            ? (entity: "EntityData", ticks: "TicksInHive", minimum: "MinOccupationTicks")
            : (entity: "entity_data", ticks: "ticks_in_hive", minimum: "min_ticks_in_hive")
        var entity = NBTCompound(["id": .string("minecraft:bee"), "test:empty": .list(type: listType, []), "test:long": .long(marker)])
        entity["active_effects"] = effects
        return .compound([fields.entity: .compound(entity), fields.ticks: .int(20), fields.minimum: .int(600)])
    }

    private func containerItem(_ id: String, slot: Int32, type: UInt8, list: [NBT] = []) -> NBT {
        .compound(["slot": .int(slot), "item": stack(id, type: type, marker: 9_007_199_254_740_993, list: list)])
    }

    private func legacyItem(_ id: String, field: String, values: [NBT]) -> NBT {
        .compound([
            "Slot": .byte(0), "id": .string(id), "Count": .byte(1),
            "tag": .compound([field: .list(type: 10, values), "test:foreign": SaveWorldFixture.typed]),
        ])
    }

    private func stack(_ id: String, type: UInt8, marker: Int64, list: [NBT] = []) -> NBT {
        .compound([
            "id": .string(id), "count": .int(1),
            "components": .compound([
                "minecraft:custom_data": .compound(["test:empty": .list(type: type, list), "test:long": .long(marker)])
            ]),
        ])
    }
}
