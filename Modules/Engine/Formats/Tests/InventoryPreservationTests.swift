import Formats
import WorldModel
import XCTest

final class InventoryPreservationTests: XCTestCase {
    func testAmbiguousInventoriesKeepTypesOnlyWhenTheirExactTextIsUnchanged() throws {
        for key in ["Items", "Inventory", "EnderItems"] {
            for slot in [NBT.byte(0), nil] {
                let first = item("minecraft:stone", slot: slot, type: 4)
                let second = item("minecraft:dirt", slot: slot, type: 8)
                let original = NBT.compound([key: .list(type: 10, [first, second])])
                let unchanged = try SNBT.decode(SNBT.encode(original))
                XCTAssertEqual(try unchanged.preservingEmptyListTypes(from: original), original)
                for items in [[second, first], [second], [first, item("minecraft:glass", slot: slot, type: 0), second], []] {
                    let changed = try SNBT.decode(SNBT.encode(.compound([key: .list(type: 10, items)])))
                    XCTAssertThrowsError(try changed.preservingEmptyListTypes(from: original)) {
                        XCTAssertTrue($0.localizedDescription.contains("ambiguous inventory"))
                    }
                }
            }
        }
    }

    func testMissingOrDuplicateCurrentSlotsCannotBorrowTypesFromUniqueOriginalSlots() throws {
        let original = NBT.compound([
            "Items": .list(type: 10, [item("minecraft:stone", slot: .byte(0), type: 4), item("minecraft:dirt", slot: .byte(1), type: 8)])
        ])
        for slot in [NBT.byte(0), nil] {
            let changed = NBT.compound([
                "Items": .list(type: 10, [item("minecraft:dirt", slot: slot, type: 0), item("minecraft:stone", slot: .byte(0), type: 0)])
            ])
            XCTAssertThrowsError(try changed.preservingEmptyListTypes(from: original))
        }
    }

    func testAmbiguousInventoryWithoutTypedListsDoesNotIntroduceANewRestriction() throws {
        let first = item("minecraft:stone", slot: .byte(0), type: 0)
        let second = item("minecraft:dirt", slot: .byte(0), type: 0)
        let original = NBT.compound(["Items": .list(type: 10, [first, second])])
        let changed = NBT.compound(["Items": .list(type: 10, [second, first])])
        XCTAssertEqual(try changed.preservingEmptyListTypes(from: original), changed)
    }

    func testCanonicallyEqualUnicodeIsStillAChangedAmbiguousInventory() throws {
        let first = item("minecraft:stone", slot: .byte(0), type: 4)
        let second = item("minecraft:dirt", slot: .byte(0), type: 8)
        let original = NBT.compound(["Items": .list(type: 10, [first, second])])
        let text = try SNBT.encode(original).replacingOccurrences(of: "\u{e9}", with: "e\u{301}")
        XCTAssertThrowsError(try SNBT.decode(text).preservingEmptyListTypes(from: original))
    }

    private func item(_ id: String, slot: NBT?, type: UInt8) -> NBT {
        var fields = NBTCompound(["id": .string(id), "mod:\u{e9}": .string("Foreign \u{e9} 🐈"), "empty": .list(type: type, [])])
        fields["Slot"] = slot
        return .compound(fields)
    }

    func testReorderedRemovedAndInsertedSlotsKeepTheirOwnEmptyListTypes() throws {
        let helmet: NBT = .compound(["Slot": .byte(103), "components": .compound(["empty": .list(type: 4, [])])])
        let hand: NBT = .compound(["Slot": .byte(3), "components": .compound(["empty": .list(type: 8, [])])])
        let parsedHelmet: NBT = .compound(["Slot": .byte(103), "components": .compound(["empty": .list(type: 0, [])])])
        let parsedHand: NBT = .compound(["Slot": .byte(3), "components": .compound(["empty": .list(type: 0, [])])])
        let inserted: NBT = .compound(["Slot": .byte(5), "components": .compound(["empty": .list(type: 0, [])])])
        for key in ["Items", "Inventory", "EnderItems"] {
            let original: NBT = .compound([key: .list(type: 10, [helmet, hand])])
            for (parsed, expected) in [
                ([parsedHand, parsedHelmet], [hand, helmet]), ([parsedHelmet], [helmet]),
                ([parsedHand, inserted, parsedHelmet], [hand, inserted, helmet]),
            ] {
                let root: NBT = .compound([key: .list(type: 10, parsed)])
                XCTAssertEqual(try root.preservingEmptyListTypes(from: original), .compound([key: .list(type: 10, expected)]), key)
            }
        }
    }

    func testContainerComponentKeepsItsOwnTypesAcrossReorderRemovalAndInsertion() throws {
        let first = containerItem("minecraft:stone", slot: 2, type: 4)
        let second = containerItem("minecraft:dirt", slot: 7, type: 8)
        let inserted = containerItem("minecraft:glass", slot: 1, type: 0)
        let original = container([first, second])
        for entries in [[second, first], [second], [second, inserted, first]] {
            let expected = container(entries)
            let parsed = try SNBT.decode(SNBT.encode(expected))
            XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), expected)
        }
    }

    func testAmbiguousContainerComponentRejectsOnlyChangesWithTypesAtRisk() throws {
        for slot in [0, nil] as [Int32?] {
            let first = containerItem("minecraft:stone", slot: slot, type: 4)
            let second = containerItem("minecraft:dirt", slot: slot, type: 8)
            let original = container([first, second])
            let unchanged = try SNBT.decode(SNBT.encode(original))
            XCTAssertEqual(try unchanged.preservingEmptyListTypes(from: original), original)
            let changed = try SNBT.decode(SNBT.encode(container([second, first])))
            XCTAssertThrowsError(try changed.preservingEmptyListTypes(from: original)) {
                XCTAssertTrue($0.localizedDescription.contains("unique slot"))
            }
            XCTAssertEqual(try changed.preservingEmptyListTypes(from: unchanged), changed)
        }
    }

    func testSameNamedFieldInsideCustomDataKeepsItsOrderedTypes() throws {
        let first = containerItem("minecraft:stone", slot: 2, type: 4)
        let second = containerItem("minecraft:dirt", slot: 2, type: 8)
        let foreignPath = NBTPath(components: [.key("components"), .key("minecraft:custom_data"), .key("minecraft:container")])
        let original: NBT = .compound([
            "id": .string("minecraft:shulker_box"),
            "components": .compound([
                "minecraft:custom_data": .compound(["minecraft:container": .list(type: 10, [first, second])])
            ]),
        ])
        let edited = try NBTPath("item.count").replacing(in: first, with: .int(3))
        let expected = try foreignPath.replacing(in: original, with: .list(type: 10, [edited, second]))
        let parsed = try SNBT.decode(SNBT.encode(expected))
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), expected)
    }

    func testChargedProjectilesWithTheSameIDKeepTheirTypesAfterReorderRemovalAndEdit() throws {
        let first = stack("minecraft:arrow", type: 4, marker: 9_007_199_254_740_993)
        let second = stack("minecraft:arrow", type: 8, marker: 9_007_199_254_740_995)
        let original = crossbow([first, second])
        let edited = try NBTPath("count").replacing(in: second, with: .int(2))
        for entries in [[second, first], [second], [edited, first]] {
            let expected = crossbow(entries)
            let parsed = try SNBT.decode(SNBT.encode(expected))
            XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), expected)
        }
    }

    func testIndistinguishableProjectileDeletionRefusesOnlyWhenTypesDiffer() throws {
        let first = stack("minecraft:arrow", type: 4, marker: 9_007_199_254_740_993)
        let second = stack("minecraft:arrow", type: 8, marker: 9_007_199_254_740_993)
        let original = crossbow([first, second])
        let unchanged = try SNBT.decode(SNBT.encode(original))
        XCTAssertEqual(try unchanged.preservingEmptyListTypes(from: original), original)
        let parsed = try SNBT.decode(SNBT.encode(crossbow([first])))
        XCTAssertThrowsError(try parsed.preservingEmptyListTypes(from: original)) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to minecraft:charged_projectiles"))
        }
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: crossbow([first, first])), crossbow([first]))
    }

    func testBundlePreservesInputOrderAndNamesTheComponentOnAmbiguousRemoval() throws {
        let stone = stack("minecraft:stone", type: 4, marker: 9_007_199_254_740_993)
        let oak = stack("minecraft:oak_planks", type: 8, marker: 9_007_199_254_740_995)
        let original = bundle([stone, oak])
        let expected = bundle([oak, stone])
        let reordered = try SNBT.decode(SNBT.encode(expected))
        XCTAssertEqual(try reordered.preservingEmptyListTypes(from: original), expected)

        let otherStone = stack("minecraft:stone", type: 8, marker: 9_007_199_254_740_993)
        let removed = try SNBT.decode(SNBT.encode(bundle([stone, oak])))
        XCTAssertThrowsError(try removed.preservingEmptyListTypes(from: bundle([stone, otherStone, oak]))) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to minecraft:bundle_contents"))
        }
    }

    func testAmbiguousBundleClearingRefusesWhenOnlyOneCandidateHasTheListType() throws {
        let typed = stack("minecraft:stone", type: 8, marker: 9_007_199_254_740_993, list: [.string("Word")])
        let untyped = stack("minecraft:stone", type: 0, marker: 9_007_199_254_740_995)
        let edited = stack("minecraft:stone", type: 0, marker: 9_007_199_254_740_997)
        let raw = try SNBT.decode(SNBT.encode(bundle([edited])))
        XCTAssertThrowsError(try raw.preservingEmptyListTypes(from: bundle([typed, untyped]))) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to minecraft:bundle_contents"))
        }
    }

    func testClearingAProjectileListRefusesWhenItsOriginalTypeCannotBeMatched() throws {
        let first = stack("minecraft:arrow", type: 4, marker: 9_007_199_254_740_993, list: [.long(42)])
        let second = stack("minecraft:arrow", type: 8, marker: 9_007_199_254_740_993, list: [.string("Old text")])
        let cleared = stack("minecraft:arrow", type: 8, marker: 9_007_199_254_740_993)
        let parsed = try SNBT.decode(SNBT.encode(crossbow([cleared])))
        XCTAssertThrowsError(try parsed.preservingEmptyListTypes(from: crossbow([first, second]))) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to minecraft:charged_projectiles"))
        }
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: crossbow([second])), crossbow([cleared]))
    }

    func testLegacyProjectileMatchingUsesTheHistoricalCrossbowTag() throws {
        func projectile(_ type: UInt8) -> NBT {
            .compound([
                "id": .string("minecraft:arrow"), "Count": .byte(1),
                "tag": .compound(["test:empty": .list(type: type, [])]),
            ])
        }
        func item(_ id: String, countKey: String, count: NBT, projectiles: [NBT]) -> NBT {
            .compound([
                "id": .string(id), countKey: count,
                "tag": .compound(["Charged": .byte(1), "ChargedProjectiles": .list(type: 10, projectiles)]),
            ])
        }
        let first = projectile(4)
        let second = projectile(8)
        for (id, countKey, count) in [
            ("minecraft:crossbow", "Count", NBT.byte(1)), ("minecraft:crossbow", "Count", .int(1)),
            ("minecraft:stick", "Count", .byte(1)), ("minecraft:crossbow", "count", .int(1)),
        ] {
            let initial = item(id, countKey: countKey, count: count, projectiles: [first, second])
            let edited = item(id, countKey: countKey, count: count, projectiles: [first])
            let parsed = try SNBT.decode(SNBT.encode(edited))
            if id == "minecraft:crossbow", countKey == "Count" {
                XCTAssertThrowsError(try parsed.preservingEmptyListTypes(from: initial)) {
                    XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to tag.ChargedProjectiles"))
                }
            } else {
                XCTAssertEqual(try parsed.preservingEmptyListTypes(from: initial), edited)
            }
        }
    }

    func testBeeComponentKeepsTheInputOrderAndRefusesAmbiguousEmptyListTypes() throws {
        func occupant(ticks: Int32, listType: UInt8) -> NBT {
            .compound([
                "entity_data": .compound(["id": .string("minecraft:bee"), "test:empty": .list(type: listType, [])]),
                "ticks_in_hive": .int(ticks), "min_ticks_in_hive": .int(600),
            ])
        }
        func nest(_ occupants: [NBT], customData: Bool = false) -> NBT {
            let bees = NBTCompound(["minecraft:bees": .list(type: 10, occupants)])
            let components = customData ? NBTCompound(["minecraft:custom_data": .compound(bees)]) : bees
            return .compound([
                "id": .string("minecraft:bee_nest"),
                "components": .compound(components),
            ])
        }
        let first = occupant(ticks: 10, listType: 4)
        let second = occupant(ticks: 20, listType: 8)
        let changed = occupant(ticks: 21, listType: 8)
        let original = nest([first, second])
        for occupants in [[second, first], [second], [changed, first]] {
            let expected = nest(occupants)
            let raw = try SNBT.decode(SNBT.encode(expected))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: original), expected)
        }

        let duplicate = occupant(ticks: 10, listType: 8)
        let removed = try SNBT.decode(SNBT.encode(nest([first])))
        XCTAssertThrowsError(try removed.preservingEmptyListTypes(from: nest([first, duplicate]))) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to minecraft:bees"))
        }

        let custom = nest([first], customData: true)
        let rawCustom = try SNBT.decode(SNBT.encode(custom))
        XCTAssertEqual(try rawCustom.preservingEmptyListTypes(from: nest([first, duplicate], customData: true)), custom)
    }

    func testBeeFieldsInForeignBlockTagsAndCustomDataKeepTheirOrdinaryPositions() throws {
        func occupant(tag: UInt8, marker: Int32) -> NBT {
            .compound(["test:empty": .list(type: tag, []), "test:marker": .int(marker)])
        }
        func legacyItem(id: String, blockID: String?, occupants: [NBT]) -> NBT {
            var payload = NBTCompound(["Bees": .list(type: 10, occupants)])
            payload["id"] = blockID.map(NBT.string)
            return .compound(["id": .string(id), "Count": .byte(1), "tag": .compound(["BlockEntityTag": .compound(payload)])])
        }
        func customItem(_ occupants: [NBT]) -> NBT {
            let custom = NBT.compound(["id": .string("minecraft:beehive"), "bees": .list(type: 10, occupants)])
            return .compound(["id": .string("minecraft:beehive"), "components": .compound(["minecraft:custom_data": custom])])
        }
        let first = occupant(tag: 4, marker: 1)
        let second = occupant(tag: 8, marker: 2)
        let positional = occupant(tag: 4, marker: 2)
        let foreignTags: [(String, String?)] = [("minecraft:stone", nil), ("minecraft:beehive", "test:other_block")]
        for (id, blockID) in foreignTags {
            let original = legacyItem(id: id, blockID: blockID, occupants: [first, second])
            let input = try SNBT.decode(SNBT.encode(legacyItem(id: id, blockID: blockID, occupants: [second])))
            XCTAssertEqual(try input.preservingEmptyListTypes(from: original), legacyItem(id: id, blockID: blockID, occupants: [positional]))
        }
        let input = try SNBT.decode(SNBT.encode(customItem([second])))
        XCTAssertEqual(try input.preservingEmptyListTypes(from: customItem([first, second])), customItem([positional]))
    }

    func testFlatAttributeModifiersKeepTheInputOrderWithoutInterpretingCustomData() throws {
        func modifier(_ type: String, tag: UInt8) -> NBT {
            .compound([
                "type": .string(type), "id": .string("test:shared_modifier"), "amount": .double(2),
                "operation": .string("add_value"), "test:empty": .list(type: tag, []),
            ])
        }
        func item(_ modifiers: [NBT], custom: [NBT]) -> NBT {
            .compound([
                "id": .string("minecraft:iron_sword"), "count": .int(1),
                "components": .compound([
                    "minecraft:attribute_modifiers": .list(type: 10, modifiers),
                    "minecraft:custom_data": .compound(["minecraft:attribute_modifiers": .list(type: 10, custom)]),
                ]),
            ])
        }

        let damage = modifier("minecraft:attack_damage", tag: 4)
        let armor = modifier("minecraft:armor", tag: 8)
        let moved = try NBTPath("amount").replacing(in: armor, with: .double(3))
        let movedCustom = try NBTPath("test:empty").replacing(in: moved, with: .list(type: 4, []))
        let movedDamage = try NBTPath("test:empty").replacing(in: damage, with: .list(type: 8, []))
        let original = item([damage, armor], custom: [damage, armor])
        let edited = item([moved, damage], custom: [moved, damage])
        let result = try SNBT.decode(SNBT.encode(edited)).preservingEmptyListTypes(from: original)
        XCTAssertEqual(result, item([moved, damage], custom: [movedCustom, movedDamage]))
    }

    func testLegacyModifierAndEnchantmentListsKeepReorderedTypesAtTheirItemPaths() throws {
        struct Example {
            let id: String?
            let field: String
            var countKey = "Count"
            var owned = true
        }
        let cases = [
            Example(id: "minecraft:crossbow", field: "AttributeModifiers"),
            Example(id: "minecraft:iron_sword", field: "Enchantments"),
            Example(id: "enchanted_book", field: "StoredEnchantments"),
            Example(id: "mod:enchanted_book", field: "StoredEnchantments", owned: false),
            Example(id: "minecraft:iron_sword", field: "Enchantments", countKey: "count", owned: false),
            Example(id: nil, field: "AttributeModifiers", owned: false),
        ]
        for example in cases {
            func entry(first: Bool, tag: UInt8) -> NBT {
                var fields = NBTCompound(["test:history": .list(type: tag, [])])
                if example.field == "AttributeModifiers" {
                    fields["AttributeName"] = .string(first ? "minecraft:generic.attack_damage" : "minecraft:generic.armor")
                    fields["UUID"] = .ints([1, 2, 3, 4])
                    fields["Amount"] = .double(2)
                } else {
                    fields["id"] = .string(first ? "minecraft:sharpness" : "minecraft:unbreaking")
                    fields["lvl"] = .short(2)
                }
                return .compound(fields)
            }
            func item(_ entries: [NBT], custom: [NBT]) -> NBT {
                var fields = NBTCompound([
                    example.countKey: example.countKey == "Count" ? .byte(1) : .int(1),
                    "tag": .compound([
                        example.field: .list(type: 10, entries),
                        "test:foreign": .compound([example.field: .list(type: 10, custom)]),
                    ]),
                ])
                fields["id"] = example.id.map(NBT.string)
                return .compound(fields)
            }
            let first = entry(first: true, tag: 4)
            let second = entry(first: false, tag: 8)
            let reordered = [second, first]
            let positional = [entry(first: false, tag: 4), entry(first: true, tag: 8)]
            let raw = try SNBT.decode(SNBT.encode(item(reordered, custom: reordered)))
            let expected = item(example.owned ? reordered : positional, custom: positional)
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: item([first, second], custom: [first, second])), expected, example.field)
        }
    }

    func testPotionEffectMatchingPreservesOrderAndLeavesForeignItemFieldsOrdered() throws {
        func effect(_ id: String, type: UInt8) -> NBT {
            .compound(["id": .string(id), "duration": .int(200), "test:history": .list(type: type, [])])
        }
        func contents(_ effects: [NBT]) -> NBT {
            .compound(["custom_effects": .list(type: 10, effects)])
        }
        func potion(_ effects: [NBT], custom: [NBT], component: String) -> NBT {
            .compound([
                "id": .string("minecraft:potion"), "count": .int(1),
                "components": .compound([
                    component: contents(effects),
                    "minecraft:custom_data": .compound(["minecraft:potion_contents": contents(custom)]),
                ]),
            ])
        }
        func legacyStack(_ id: String, effects: [NBT]) -> NBT {
            .compound([
                "id": .string(id), "Count": .byte(1),
                "tag": .compound(["custom_potion_effects": .list(type: 10, effects)]),
            ])
        }

        let speed = effect("minecraft:speed", type: 4)
        let poison = effect("minecraft:poison", type: 8)
        let regeneration = effect("minecraft:regeneration", type: 0)
        let reordered = [effect("poison", type: 8), speed, regeneration]
        let positional = [effect("poison", type: 4), effect("minecraft:speed", type: 8), regeneration]
        for component in ["minecraft:potion_contents", "potion_contents"] {
            let original = potion([speed, poison], custom: [speed, poison], component: component)
            let parsed = try SNBT.decode(SNBT.encode(potion(reordered, custom: reordered, component: component)))
            XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), potion(reordered, custom: positional, component: component))
        }

        for id in ["minecraft:potion", "splash_potion", "minecraft:lingering_potion", "minecraft:tipped_arrow", "minecraft:stone", "mod:potion"] {
            let original = legacyStack(id, effects: [speed, poison])
            let parsed = try SNBT.decode(SNBT.encode(legacyStack(id, effects: reordered)))
            let expected = legacyStack(id, effects: id == "minecraft:stone" || id == "mod:potion" ? positional : reordered)
            XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), expected, id)
        }
    }

    func testFireworkExplosionEditsPreserveTypesInBothItemSchemas() throws {
        func explosion(color: Int32, history: NBT) -> NBT {
            .compound(["shape": .string("small_ball"), "colors": .ints([color]), "test:history": history])
        }
        func modern(_ component: String, explosions: [NBT], custom: [NBT]) -> NBT {
            .compound([
                "id": .string("minecraft:firework_rocket"), "count": .int(1),
                "components": .compound([
                    component: .compound(["explosions": .list(type: 10, explosions)]),
                    "minecraft:custom_data": .compound(["minecraft:fireworks": .compound(["explosions": .list(type: 10, custom)])]),
                ]),
            ])
        }
        func legacy(_ id: String, explosions: [NBT]) -> NBT {
            .compound([
                "id": .string(id), "Count": .byte(1),
                "tag": .compound(["Fireworks": .compound(["Explosions": .list(type: 10, explosions)])]),
            ])
        }

        let first = explosion(color: 0xff_0000, history: .list(type: 4, []))
        let second = explosion(color: 0x00_00ff, history: .list(type: 8, [.string("Original value")]))
        let changed = explosion(color: 0x00_ff00, history: .list(type: 8, []))
        let new = explosion(color: 0xff_ff00, history: .list(type: 0, []))
        let editedOrder = [changed, first]
        let reorderedWithNew = [second, first, new]
        let positional = [
            explosion(color: 0x00_ff00, history: .list(type: 4, [])), explosion(color: 0xff_0000, history: .list(type: 8, [])),
        ]
        for component in ["minecraft:fireworks", "fireworks"] {
            let original = modern(component, explosions: [first, second], custom: [first, second])
            let edited = modern(component, explosions: editedOrder, custom: editedOrder)
            let raw = try SNBT.decode(SNBT.encode(edited))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: original), modern(component, explosions: editedOrder, custom: positional))

            let inserted = modern(component, explosions: reorderedWithNew, custom: [first, second])
            let insertedRaw = try SNBT.decode(SNBT.encode(inserted))
            XCTAssertEqual(try insertedRaw.preservingEmptyListTypes(from: original), inserted)
        }
        for (id, explosions) in [
            ("minecraft:firework_rocket", editedOrder), ("firework_rocket", editedOrder), ("minecraft:stone", positional), ("mod:firework_rocket", positional),
        ] {
            let original = legacy(id, explosions: [first, second])
            let raw = try SNBT.decode(SNBT.encode(legacy(id, explosions: editedOrder)))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: original), legacy(id, explosions: explosions), id)
        }
    }

    func testFoodEffectListsKeepTypesWithTheirEffectsAndLeaveForeignListsOrdered() throws {
        func effect(_ id: String, duration: Int32, history: NBT) -> NBT {
            .compound(["id": .string(id), "duration": .int(duration), "test:history": history])
        }
        let poison = effect("minecraft:poison", duration: 200, history: .list(type: 4, []))
        let speed = effect("minecraft:speed", duration: 200, history: .list(type: 8, [.string("Original value")]))
        let editedSpeed = effect("speed", duration: 80, history: .list(type: 8, []))
        let newEffect = effect("mod:poison", duration: 40, history: .list(type: 0, []))
        let edited = [editedSpeed, poison, newEffect]
        let positional = [
            effect("speed", duration: 80, history: .list(type: 4, [])),
            effect("minecraft:poison", duration: 200, history: .list(type: 8, [])),
            newEffect,
        ]

        for (name, wrapped) in [("minecraft:suspicious_stew_effects", false), ("suspicious_stew_effects", false), ("minecraft:food", true), ("food", true)] {
            func component(_ effects: [NBT]) -> NBT {
                guard wrapped else { return .list(type: 10, effects) }
                let entries = effects.map { NBT.compound(["effect": $0, "probability": .float(0.5)]) }
                return .compound(["nutrition": .int(6), "saturation": .float(0.5), "effects": .list(type: 10, entries)])
            }
            func item(_ effects: [NBT], custom: [NBT]) -> NBT {
                .compound([
                    "id": .string(wrapped ? "minecraft:bread" : "minecraft:suspicious_stew"), "count": .int(1),
                    "components": .compound([name: component(effects), "minecraft:custom_data": .compound([name: component(custom)])]),
                ])
            }
            let original = item([poison, speed], custom: [poison, speed])
            let raw = try SNBT.decode(SNBT.encode(item(edited, custom: edited)))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: original), item(edited, custom: positional), name)
        }

        func legacy(_ id: String, effects: [NBT]) -> NBT {
            .compound(["id": .string(id), "Count": .byte(1), "tag": .compound(["effects": .list(type: 10, effects)])])
        }
        for (id, expected) in [("minecraft:suspicious_stew", edited), ("suspicious_stew", edited), ("mod:suspicious_stew", positional)] {
            let original = legacy(id, effects: [poison, speed])
            let raw = try SNBT.decode(SNBT.encode(legacy(id, effects: edited)))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: original), legacy(id, effects: expected), id)
        }
    }

    func testConsumeActionsAndAppliedEffectsKeepTypesWithTheirOwnRecords() throws {
        func status(_ id: String, duration: Int32, history: NBT) -> NBT {
            .compound(["id": .string(id), "duration": .int(duration), "test:history": history])
        }
        func apply(_ type: String, chance: Float, effects: [NBT]) -> NBT {
            .compound(["type": .string(type), "probability": .float(chance), "effects": .list(type: 10, effects)])
        }
        func sound(_ type: String, _ sound: String, history: NBT) -> NBT {
            .compound(["type": .string(type), "sound": .string(sound), "test:history": history])
        }
        let speed = status("minecraft:speed", duration: 160, history: .list(type: 4, []))
        let regeneration = status("minecraft:regeneration", duration: 100, history: .list(type: 8, [.string("Previous")]))
        let changed = status("regeneration", duration: 180, history: .list(type: 8, []))
        let originalApply = apply("minecraft:apply_effects", chance: 0.75, effects: [speed, regeneration])
        let editedApply = apply("apply_effects", chance: 0.5, effects: [changed, speed])
        let originalSound = sound("minecraft:play_sound", "minecraft:entity.generic.eat", history: .list(type: 2, [.short(12)]))
        let editedSound = sound("play_sound", "minecraft:entity.generic.drink", history: .list(type: 2, []))
        let originalMod = apply("mod:apply_effects", chance: 0.75, effects: [speed, regeneration])
        let editedMod = apply("mod:apply_effects", chance: 0.5, effects: [changed, speed])
        let positional = [
            status("regeneration", duration: 180, history: .list(type: 4, [])),
            status("minecraft:speed", duration: 160, history: .list(type: 8, [])),
        ]
        for (component, key) in [("minecraft:consumable", "on_consume_effects"), ("death_protection", "death_effects")] {
            func item(_ actions: [NBT], foreign: NBT) -> NBT {
                let record = NBT.compound([
                    "id": .string("mod:record"), "components": .compound([component: .compound([key: .list(type: 10, [foreign])])]),
                ])
                return .compound([
                    "id": .string("minecraft:apple"), "count": .int(1),
                    "components": .compound([
                        component: .compound([key: .list(type: 10, actions)]), "minecraft:custom_data": .compound(["mod:record": record]),
                    ]),
                ])
            }
            let original = item([originalApply, originalSound, originalMod], foreign: originalApply)
            let edited = item([editedSound, editedApply, editedMod], foreign: editedApply)
            let expected = item(
                [editedSound, editedApply, apply("mod:apply_effects", chance: 0.5, effects: positional)],
                foreign: apply("apply_effects", chance: 0.5, effects: positional))
            let raw = try SNBT.decode(SNBT.encode(edited))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: original), expected, component)
        }
    }

    func testAmbiguousAppliedEffectRemovalReportsTheNestedEffectPath() throws {
        let first = NBT.compound(["id": .string("minecraft:speed"), "duration": .int(80), "test:history": .list(type: 4, [])])
        let second = NBT.compound(["id": .string("minecraft:speed"), "duration": .int(80), "test:history": .list(type: 8, [])])
        func item(_ effects: [NBT]) -> NBT {
            let action = NBT.compound(["type": .string("minecraft:apply_effects"), "effects": .list(type: 10, effects)])
            return .compound([
                "id": .string("minecraft:totem_of_undying"), "count": .int(1),
                "components": .compound(["minecraft:death_protection": .compound(["death_effects": .list(type: 10, [action])])]),
            ])
        }
        let raw = try SNBT.decode(SNBT.encode(item([first])))
        XCTAssertThrowsError(try raw.preservingEmptyListTypes(from: item([first, second]))) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to minecraft:death_protection.death_effects[0].effects"))
        }
    }

    func testBannerPatternsKeepTypesWithTheirLayersAndLeaveForeignListsOrdered() throws {
        func layer(color: String, history: NBT) -> NBT {
            .compound(["pattern": .string("minecraft:stripe_bottom"), "color": .string(color), "test:history": history])
        }
        let first = layer(color: "red", history: .list(type: 4, []))
        let second = layer(color: "blue", history: .list(type: 8, [.string("Original value")]))
        let changed = layer(color: "white", history: .list(type: 8, []))
        let edited = [changed, first]
        let positional = [layer(color: "white", history: .list(type: 4, [])), layer(color: "red", history: .list(type: 8, []))]

        for name in ["minecraft:banner_patterns", "banner_patterns"] {
            func item(_ patterns: [NBT], custom: [NBT]) -> NBT {
                .compound([
                    "id": .string("minecraft:shield"), "count": .int(1),
                    "components": .compound([
                        name: .list(type: 10, patterns),
                        "minecraft:custom_data": .compound([name: .list(type: 10, custom)]),
                    ]),
                ])
            }
            let original = item([first, second], custom: [first, second])
            let raw = try SNBT.decode(SNBT.encode(item(edited, custom: edited)))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: original), item(edited, custom: positional), name)
        }

        let legacyItems: [(id: String, blockID: String?, expected: [NBT])] = [
            ("minecraft:light_blue_banner", nil, edited), ("shield", "minecraft:banner", edited),
            ("minecraft:shield", "mod:banner", positional), ("mod:red_banner", nil, positional),
            ("minecraft:blue_wall_banner", nil, positional),
        ]
        for (id, blockID, expected) in legacyItems {
            func item(_ patterns: [NBT]) -> NBT {
                var data = NBTCompound(["Patterns": .list(type: 10, patterns)])
                data["id"] = blockID.map(NBT.string)
                return .compound(["id": .string(id), "Count": .byte(1), "tag": .compound(["BlockEntityTag": .compound(data)])])
            }
            let raw = try SNBT.decode(SNBT.encode(item(edited)))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: item([first, second])), item(expected), id)
        }

        let unrelated = { (patterns: [NBT]) in NBT.compound(["id": .string("mod:banner"), "patterns": .list(type: 10, patterns)]) }
        let raw = try SNBT.decode(SNBT.encode(unrelated(edited)))
        XCTAssertEqual(try raw.preservingEmptyListTypes(from: unrelated([first, second])), unrelated(positional))
    }

    func testItemBlockRuleListsKeepInputOrderInWrappedAndDirectComponents() throws {
        let forms: [(String, String?)] = [
            ("minecraft:can_break", "predicates"), ("can_break", nil),
            ("minecraft:can_place_on", "predicates"), ("can_place_on", nil),
            ("minecraft:tool", "rules"), ("tool", "rules"),
        ]
        for (component, key) in forms {
            func rule(variant: Int, history: NBT) -> NBT {
                let typed = NBT.compound(["test:history": history])
                if key == "rules" {
                    return .compound(["blocks": .string("minecraft:stone"), "speed": .float(Float(variant + 2)), "test:metadata": typed])
                }
                return .compound([
                    "blocks": .string("minecraft:chest"), "state": .compound(["facing": .string(["north", "east", "south"][variant])]), "nbt": typed,
                ])
            }
            func list(_ rules: [NBT]) -> NBT {
                let entries = NBT.list(type: 10, rules)
                return key.map { .compound([$0: entries]) } ?? entries
            }
            func item(_ value: NBT, custom: NBT) -> NBT {
                .compound([
                    "id": .string("minecraft:iron_pickaxe"), "count": .int(1),
                    "components": .compound([component: value, "minecraft:custom_data": .compound([component: custom])]),
                ])
            }
            let first = rule(variant: 0, history: .list(type: 4, []))
            let second = rule(variant: 1, history: .list(type: 8, [.string("Original value")]))
            let changed = rule(variant: 2, history: .list(type: 8, []))
            let original = list([first, second])
            let edited = list([changed, first])
            let positional = list([rule(variant: 2, history: .list(type: 4, [])), rule(variant: 0, history: .list(type: 8, []))])
            let raw = try SNBT.decode(SNBT.encode(item(edited, custom: edited)))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: item(original, custom: original)), item(edited, custom: positional), component)

            if key == nil {
                let single = item(changed, custom: changed)
                let parsed = try SNBT.decode(SNBT.encode(single))
                XCTAssertEqual(try parsed.preservingEmptyListTypes(from: item(second, custom: second)), single, component)
            }
        }
    }

    func testStructuredItemTextKeepsTypesWithEditedAndReorderedFragments() throws {
        func fragment(_ text: String, _ history: NBT) -> NBT {
            .compound(["text": .string(text), "test:history": history])
        }
        func text(_ parts: NBT) -> NBT {
            .compound(["text": .string("Label"), "extra": parts])
        }
        func writtenBook(_ page: NBT) -> NBT {
            .compound(["pages": .list(type: 10, [page, .compound(["raw": .string("Other")])])])
        }
        let forms: [(component: String, field: String, render: (NBT) -> NBT)] = [
            ("minecraft:lore", "lines", { $0 }),
            ("lore", "wrapped list", { .list(type: 10, [.compound(["": $0]), .compound(["text": .string("Next")])]) }),
            ("lore", "nested list", { .list(type: 9, [$0]) }),
            ("minecraft:custom_name", "extra", text),
            ("item_name", "with", { .compound(["translate": .string("test.label"), "with": $0]) }),
            ("minecraft:item_name", "separator", { .compound(["selector": .string("@a"), "separator": text($0)]) }),
            (
                "minecraft:custom_name", "hoverEvent",
                { .compound(["text": .string("Label"), "hoverEvent": .compound(["action": .string("show_text"), "contents": text($0)])]) }
            ),
            (
                "minecraft:custom_name", "hover_event",
                { .compound(["text": .string("Label"), "hover_event": .compound(["action": .string("show_text"), "value": text($0)])]) }
            ),
            ("minecraft:written_book_content", "raw and filtered page", { writtenBook(.compound(["raw": text($0), "filtered": text($0)])) }),
            ("written_book_content", "direct page", { writtenBook(text($0)) }),
        ]
        let first = fragment("First", .list(type: 4, []))
        let second = fragment("Second", .list(type: 8, [.string("Previous")]))
        let changed = fragment("Edited", .list(type: 8, []))
        let literal = NBT.compound(["": .string("Literal")])
        let original = NBT.list(type: 10, [first, second, literal])
        let edited = NBT.list(type: 10, [changed, first, literal])
        let positional = NBT.list(type: 10, [fragment("Edited", .list(type: 4, [])), fragment("First", .list(type: 8, [])), literal])
        for (component, field, render) in forms {
            func item(_ value: NBT, custom: NBT) -> NBT {
                .compound([
                    "id": .string("minecraft:written_book"), "count": .int(1),
                    "components": .compound([component: render(value), "minecraft:custom_data": .compound([component: render(custom)])]),
                ])
            }
            let raw = try SNBT.decode(SNBT.encode(item(edited, custom: edited)))
            XCTAssertEqual(try raw.preservingEmptyListTypes(from: item(original, custom: original)), item(edited, custom: positional), field)
        }
    }

    func testAmbiguousItemTextFragmentRemovalReportsTheOwnedTextPath() throws {
        let first = NBT.compound(["text": .string("Same"), "test:history": .list(type: 4, [])])
        let second = NBT.compound(["text": .string("Same"), "test:history": .list(type: 8, [])])
        func item(_ parts: [NBT]) -> NBT {
            .compound([
                "id": .string("minecraft:paper"), "count": .int(1),
                "components": .compound([
                    "minecraft:custom_name": .compound(["text": .string("Label"), "extra": .list(type: 10, parts)])
                ]),
            ])
        }
        let raw = try SNBT.decode(SNBT.encode(item([first])))
        XCTAssertThrowsError(try raw.preservingEmptyListTypes(from: item([first, second]))) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous changes to minecraft:custom_name.extra"))
        }
    }

    func testProfilePropertiesUseExactNamesAfterReorderAndLeaveForeignListsOrdered() throws {
        func property(_ name: String, value: String, history: NBT) -> NBT {
            .compound(["name": .string(name), "value": .string(value), "test:history": history])
        }
        let first = property("textures", value: "First", history: .list(type: 4, [.long(42)]))
        let second = property("Textures", value: "Second", history: .list(type: 8, [.string("Before")]))
        let retained = property("textures", value: "Retained", history: .list(type: 3, []))
        let editedFirst = property("textures", value: "Changed first", history: .list(type: 4, []))
        let editedSecond = property("Textures", value: "Changed second", history: .list(type: 8, []))
        let original = [first, second, retained]
        let edited = [editedSecond, retained, editedFirst]
        let positional = [
            property("Textures", value: "Changed second", history: .list(type: 4, [])),
            property("textures", value: "Retained", history: .list(type: 8, [])),
            property("textures", value: "Changed first", history: .list(type: 3, [])),
        ]

        for name in ["minecraft:profile", "profile"] {
            func item(_ records: [NBT], foreign: [NBT]) -> NBT {
                let foreignProfile = NBT.compound(["properties": .list(type: 10, foreign)])
                let data = NBT.compound(["id": .string("test:record"), "components": .compound([name: foreignProfile])])
                return .compound([
                    "id": .string("minecraft:player_head"), "count": .int(1),
                    "components": .compound([
                        name: .compound(["properties": .list(type: 10, records)]), "mod:profile": foreignProfile,
                        "custom_data": .compound(["test:record": data]),
                    ]),
                ])
            }
            let parsed = try SNBT.decode(SNBT.encode(item(edited, foreign: edited)))
            XCTAssertEqual(try parsed.preservingEmptyListTypes(from: item(original, foreign: original)), item(edited, foreign: positional), name)
        }
    }

    func testAmbiguousLegacyProfilePropertyNamesTheQuotedPathOnlyOnPlayerHeads() throws {
        let first = NBT.compound(["Value": .string("Fixture"), "test:history": .list(type: 4, [])])
        let second = NBT.compound(["Value": .string("Fixture"), "test:history": .list(type: 8, [])])
        func item(_ id: String, _ entries: [NBT]) -> NBT {
            let profile = NBT.compound(["Properties": .compound(["test:texture.layer": .list(type: 10, entries)])])
            return .compound(["id": .string(id), "Count": .byte(1), "tag": .compound(["SkullOwner": profile])])
        }
        let parsed = try SNBT.decode(SNBT.encode(item("minecraft:player_head", [first])))
        XCTAssertThrowsError(try parsed.preservingEmptyListTypes(from: item("minecraft:player_head", [first, second]))) {
            XCTAssertTrue($0.localizedDescription.contains(#"ambiguous changes to tag.SkullOwner.Properties["test:texture.layer"]"#))
        }
        let foreign = item("minecraft:paper", [first])
        let foreignRaw = try SNBT.decode(SNBT.encode(foreign))
        XCTAssertEqual(try foreignRaw.preservingEmptyListTypes(from: item("minecraft:paper", [first, second])), foreign)
    }

    func testLegacyTrialSpawnerListsFollowRecordKeysAndStayScopedToTheirOwner() throws {
        let layouts: [(key: String, first: String, second: String, data: (String) -> NBT)] = [
            ("spawn_potentials", "zombie", "skeleton", { .compound(["entity": .compound(["id": .string($0)])]) }),
            ("loot_tables_to_eject", "spawners/trial_chamber/key", "spawners/trial_chamber/consumables", { .string($0) }),
        ]
        for (key, first, second, data) in layouts {
            func weighted(_ id: String, weight: Int32, tag: UInt8) -> NBT {
                .compound(["data": data(id), "weight": .int(weight), "test:history": .list(type: tag, [])])
            }
            let original = [weighted("minecraft:" + first, weight: 1, tag: 4), weighted("minecraft:" + second, weight: 2, tag: 8)]
            let revised = [weighted(second, weight: 3, tag: 8), weighted(first, weight: 4, tag: 4)]
            let positional = [weighted(second, weight: 3, tag: 4), weighted(first, weight: 4, tag: 8)]
            for (id, config, expected) in [
                ("minecraft:trial_spawner", false, revised), ("mod:trial_spawner", false, positional), ("minecraft:trial_spawner", true, positional),
            ] {
                func block(_ entries: [NBT]) -> NBT {
                    var fields = NBTCompound(["id": .string(id), key: .list(type: 10, entries)])
                    if config { fields["normal_config"] = .string("minecraft:trial_chamber/breeze") }
                    return .compound(fields)
                }
                let parsed = try SNBT.decode(SNBT.encode(block(revised)))
                XCTAssertEqual(try parsed.preservingEmptyListTypes(from: block(original)), block(expected), "\(id).\(key)")
            }
        }
    }

    func testLegacyTrialSpawnerEntityFieldsGiveEffectsTheirOwnIdentity() throws {
        func effect(_ id: String, duration: Int32, tag: UInt8) -> NBT {
            .compound(["id": .string(id), "duration": .int(duration), "test:history": .list(type: tag, [])])
        }
        let before = [effect("minecraft:speed", duration: 100, tag: 4), effect("minecraft:resistance", duration: 80, tag: 8)]
        let after = [effect("resistance", duration: 90, tag: 8), effect("speed", duration: 110, tag: 4)]
        let byPosition = [effect("resistance", duration: 90, tag: 4), effect("speed", duration: 110, tag: 8)]
        func spawner(_ id: String, _ effects: [NBT]) -> NBT {
            let spawn: NBT = .compound([
                "entity": .compound(["id": .string("minecraft:zombie"), "active_effects": .list(type: 10, effects)])
            ])
            return .compound([
                "id": .string(id), "spawn_data": spawn,
                "spawn_potentials": .list(type: 10, [.compound(["data": spawn, "weight": .int(1)])]),
            ])
        }
        func root(_ effects: [NBT], foreign: [NBT]) -> NBT {
            .compound([
                "native": spawner("minecraft:trial_spawner", effects), "test:foreign": spawner("test:trial_spawner", foreign),
                "item": .compound([
                    "id": .string("minecraft:paper"), "components": .compound(["minecraft:custom_data": spawner("minecraft:trial_spawner", foreign)]),
                ]),
            ])
        }
        let input = try SNBT.decode(SNBT.encode(root(after, foreign: after)))
        XCTAssertEqual(try input.preservingEmptyListTypes(from: root(before, foreign: before)), root(after, foreign: byPosition))
    }

    func testMerchantOffersMatchTheSecondCostAcrossPriceEditsAndLeaveForeignListsOrdered() throws {
        func offer(_ buy: String, price: Int32, second: NBT?, tag: UInt8) -> NBT {
            var fields = NBTCompound([
                "buy": .compound(["id": .string(buy), "count": .int(price)]),
                "sell": stack("minecraft:apple", type: tag, marker: 9_007_199_254_740_993),
            ])
            fields["buyB"] = second
            return .compound(fields)
        }
        let air = NBT.compound(["id": .string("minecraft:air"), "Count": .byte(0)])
        let book = NBT.compound(["id": .string("minecraft:book"), "count": .int(1)])
        let shortBook = NBT.compound(["id": .string("book"), "count": .int(1)])
        let original = [offer("minecraft:emerald", price: 2, second: air, tag: 4), offer("minecraft:emerald", price: 5, second: book, tag: 8)]
        let revised = [offer("emerald", price: 6, second: shortBook, tag: 8), offer("emerald", price: 3, second: nil, tag: 4)]
        let positional = [offer("emerald", price: 6, second: shortBook, tag: 4), offer("emerald", price: 3, second: nil, tag: 8)]
        func merchant(_ id: String, _ recipes: [NBT]) -> NBT {
            .compound(["id": .string(id), "Offers": .compound(["Recipes": .list(type: 10, recipes)])])
        }
        func root(_ recipes: [NBT], foreign: [NBT]) -> NBT {
            .compound([
                "trader": merchant("minecraft:wandering_trader", recipes), "foreign": merchant("mod:villager", foreign),
                "item": .compound([
                    "id": .string("minecraft:paper"),
                    "components": .compound(["minecraft:custom_data": merchant("minecraft:villager", foreign)]),
                ]),
            ])
        }
        let raw = try SNBT.decode(SNBT.encode(root(revised, foreign: revised)))
        XCTAssertEqual(try raw.preservingEmptyListTypes(from: root(original, foreign: original)), root(revised, foreign: positional))
    }

    func testEntityEffectIdentityAppliesToPassengersAndLeavesOtherRootsOrdered() throws {
        func effect(_ id: String, duration: Int32, tag: UInt8) -> NBT {
            .compound(["id": .string(id), "duration": .int(duration), "test:history": .list(type: tag, [])])
        }
        let original = [effect("minecraft:speed", duration: 100, tag: 4), effect("minecraft:slowness", duration: 60, tag: 8)]
        let edited = [effect("slowness", duration: 80, tag: 8), effect("speed", duration: 120, tag: 4)]
        let byPosition = [effect("slowness", duration: 80, tag: 4), effect("speed", duration: 120, tag: 8)]
        func entity(_ effects: [NBT]) -> NBT {
            .compound(["id": .string("minecraft:zombie"), "UUID": .ints([1, 2, 3, 4]), "active_effects": .list(type: 10, effects)])
        }
        func root(_ effects: [NBT], foreign: [NBT]) -> NBT {
            let vehicle = NBT.compound([
                "id": .string("minecraft:boat"), "UUID": .ints([5, 6, 7, 8]), "Passengers": .list(type: 10, [entity(effects)]),
            ])
            return .compound(["Entities": .list(type: 10, [vehicle]), "test:foreign": entity(foreign)])
        }
        let parsed = try SNBT.decode(SNBT.encode(root(edited, foreign: edited)))
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: root(original, foreign: original)), root(edited, foreign: byPosition))
    }

    private func bundle(_ items: [NBT]) -> NBT {
        .compound([
            "id": .string("minecraft:bundle"),
            "components": .compound(["minecraft:bundle_contents": .list(type: 10, items)]),
        ])
    }

    private func crossbow(_ items: [NBT]) -> NBT {
        .compound([
            "id": .string("minecraft:crossbow"),
            "components": .compound(["minecraft:charged_projectiles": .list(type: 10, items)]),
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

    private func container(_ items: [NBT]) -> NBT {
        .compound([
            "id": .string("minecraft:shulker_box"),
            "components": .compound(["minecraft:container": .list(type: 10, items)]),
        ])
    }

    private func containerItem(_ id: String, slot: Int32?, type: UInt8) -> NBT {
        var entry = NBTCompound([
            "item": .compound([
                "id": .string(id), "count": .int(1),
                "components": .compound(["minecraft:custom_data": .compound(["test:empty": .list(type: type, [])])]),
            ])
        ])
        entry["slot"] = slot.map(NBT.int)
        return .compound(entry)
    }
}
