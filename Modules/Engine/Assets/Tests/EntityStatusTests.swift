import Assets
import WorldModel
import XCTest

final class EntityStatusTests: XCTestCase {
    func testHealthIsSavedAndOnlyNativeMaximumAttributesAreAccepted() {
        for id in ["minecraft:max_health", "minecraft:generic.max_health", "generic.max_health", "generic.maxHealth"] {
            let status = make(["Health": .float(40), "attributes": .list(type: 10, [.compound(["id": .string(id), "base": .double(60)])])])
            XCTAssertEqual(status.health, 40)
            XCTAssertEqual(status.maximumHealth, 60)
        }
        for id in ["example:max_health", "example:bonus_max_health", "minecraft:bonus_max_health"] {
            let status = make(["Health": .float(40), "Attributes": .list(type: 10, [.compound(["Name": .string(id), "Base": .double(60)])])])
            XCTAssertEqual(status.health, 40)
            XCTAssertNil(status.maximumHealth)
        }
        XCTAssertNil(make([:]).health)
        XCTAssertNil(make(["Health": .float(.nan)]).health)
        XCTAssertNil(make(["Health": .float(-1)]).health)
        XCTAssertEqual(make(["health": .double(0)]).health, 0)
        XCTAssertNil(make(["Health": .float(40)]).maximumHealth)
    }

    func testEffectsKeepNamedNamespacesLevelsAndSavedDurationsWithoutGuessingLegacyNumbers() {
        let effects: [NBT] = [
            .compound(["id": .string("speed"), "amplifier": .byte(1), "duration": .int(600)]),
            .compound(["id": .string("example:speed"), "amplifier": .int(2), "duration": .int(-1)]),
            .compound(["Id": .byte(19), "Amplifier": .byte(0), "Duration": .int(40)]),
            .compound(["duration": .int(200)]),
            .compound(["id": .string("minecraft:poison"), "duration": .int(0)]),
        ]
        let guide = ResourceGuide(entries: [.init(id: "minecraft:speed", name: "Speed", kinds: ["effect"], description: "", tags: [], properties: [:])])
        let entity = entity(["active_effects": .list(type: 10, effects)])
        let before = entity.data
        let status = EntityStatus(entity: entity, name: "Saved creature", guide: guide)
        XCTAssertEqual(status.effects.count, 4)
        XCTAssertEqual(status.effects[0].identifier, "minecraft:speed")
        XCTAssertEqual(status.effects[0].title, "Speed 2")
        XCTAssertEqual(status.effects[0].tone, .helpful)
        XCTAssertEqual(status.effects[0].duration, 600)
        XCTAssertEqual(status.effects[1].title, "example:speed 3")
        XCTAssertEqual(status.effects[1].tone, .neutral)
        XCTAssertTrue(status.effects[1].detail.contains("Infinite"))
        XCTAssertNil(status.effects[2].identifier)
        XCTAssertEqual(status.effects[2].title, "Effect #19")
        XCTAssertEqual(status.effects[3].title, "Unidentified effect")
        XCTAssertEqual(entity.data, before)
    }

    func testOnlyMeaningfulSavedFlagsAreShownInPriorityOrder() {
        let status = make(["Fire": .short(10), "Invulnerable": .byte(1), "NoAI": .byte(1), "NoGravity": .byte(1), "IsBaby": .byte(1)])
        XCTAssertEqual(status.states.map(\.name), ["On fire", "Invulnerable", "No AI", "No gravity", "Baby"])
        XCTAssertTrue(make([:]).states.isEmpty)
        XCTAssertTrue(make(["Fire": .short(-20), "NoAI": .byte(0), "Age": .int(0)]).states.isEmpty)
        XCTAssertEqual(make(["Age": .int(-24000)]).states.map(\.name), ["Baby"])
        let item = WorldEntity(id: "minecraft:item", position: .zero, yaw: 0, data: .compound(["Age": .short(-10)]))
        XCTAssertTrue(EntityStatus(entity: item, name: "Item").states.isEmpty)
    }

    func testHarmfulEffectsComeFirstAndSurfaceDepthIsOnlyShownWhenKnownAndPositive() {
        let effects = ["glowing", "speed", "wither", "example:poison", "poison"].map {
            NBT.compound(["id": .string($0), "duration": .int(200)])
        }
        let value = entity(["active_effects": .list(type: 10, effects)])
        let status = EntityStatus(entity: value, name: "Sheep", belowSurface: 12)
        XCTAssertEqual(status.effects.map(\.identifier), ["minecraft:wither", "minecraft:poison", "minecraft:speed", "minecraft:glowing", "example:poison"])
        XCTAssertEqual(status.states.map(\.name), ["12 blocks below surface"])
        for depth in [nil, 0, -1] as [Int?] { XCTAssertTrue(EntityStatus(entity: value, name: "Sheep", belowSurface: depth).states.isEmpty) }
    }

    func testPreparationIsBoundedAndLongOrMalformedEffectIDsRemainVisibleAsUnknown() {
        let values = (0..<1000).map { NBT.compound(["id": .string("example:effect_\($0)"), "duration": .int(200)]) }
        let status = make(["ActiveEffects": .list(type: 10, values)])
        XCTAssertEqual(status.effects.count, 32)
        XCTAssertEqual(status.unpreparedEffects, 968)
        XCTAssertEqual(status.detailCount, 998)
        let invalid = make(["active_effects": .list(type: 10, [.compound(["id": .string(String(repeating: "x", count: 1000)), "amplifier": .long(.max)])])])
        XCTAssertEqual(invalid.effects.count, 1)
        XCTAssertNil(invalid.effects[0].identifier)
        XCTAssertNil(invalid.effects[0].level)
    }

    func testUnknownModCreatureKeepsItsOwnIdentifierAndARegisteredNameStaysReadable() {
        let value = WorldEntity(id: "example:sheep", position: .zero, yaw: 0, data: .compound([:]))
        XCTAssertEqual(EntityStatus(entity: value, name: "Sheep").name, "Sheep · example:sheep")
        XCTAssertEqual(EntityStatus(entity: value, name: "example:sheep").name, "example:sheep")
        let guide = ResourceGuide(entries: [.init(id: "example:sheep", name: "Cloud Sheep", kinds: ["entity"], description: "", tags: [], properties: [:])])
        XCTAssertEqual(EntityStatus(entity: value, name: "Cloud Sheep", guide: guide).name, "Cloud Sheep")
    }

    func testSavedModifiersAndEquipmentKeepTheirSlotsAndUnknownItemsWithoutChangingNBT() {
        let bow: NBT = .compound(["id": .string("minecraft:bow"), "count": .int(1), "Foreign": .long(99)])
        let helmet: NBT = .compound(["id": .string("minecraft:iron_helmet"), "Count": .byte(1)])
        let data: NBT = .compound([
            "Health": .float(30), "equipment": .compound(["mainhand": bow, "head": helmet, "offhand": .compound(["count": .int(2)])]),
            "attributes": .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:generic.max_health"), "base": .double(40),
                        "modifiers": .list(
                            type: 10,
                            [
                                .compound(["id": .string("fixture:add"), "amount": .double(10), "operation": .string("add_value")]),
                                .compound(["id": .string("fixture:scale"), "amount": .double(0.5), "operation": .string("add_multiplied_base")]),
                            ]),
                    ])
                ]),
        ])
        let value = WorldEntity(id: "minecraft:skeleton", position: .zero, yaw: 0, data: data)
        let status = EntityStatus(entity: value, name: "Skeleton")
        XCTAssertEqual(status.maximumHealth, 75)
        XCTAssertEqual(status.health, 30)
        XCTAssertEqual(status.equipment.map(\.slot), [.mainhand, .offhand, .head])
        XCTAssertNil(status.equipment[1].identifier)
        XCTAssertEqual(status.equipment[1].count, 2)
        XCTAssertEqual(value.data, data)
        let legacy = make(["Equipment": .list(type: 10, [bow, .compound([:]), .compound([:]), .compound([:]), helmet])])
        XCTAssertEqual(legacy.equipment.map(\.slot), [.mainhand, .head])
        let player = WorldEntity(
            id: "minecraft:player", position: .zero, yaw: 0,
            data: .compound([
                "id": .string("minecraft:player"), "SelectedItemSlot": .int(2),
                "Inventory": .list(
                    type: 10,
                    [
                        .compound(["Slot": .byte(2), "id": .string("minecraft:bow"), "Count": .byte(1)]),
                        .compound(["Slot": .byte(103), "id": .string("minecraft:iron_helmet"), "Count": .byte(1)]),
                    ]),
            ]))
        XCTAssertEqual(EntityStatus(entity: player, name: "Saved player").equipment.map(\.slot), [.mainhand, .head])
        let moved = status.withDepth(12).withDepth(nil)
        XCTAssertNil(moved.belowSurface)
        XCTAssertEqual(moved.health, status.health)
        XCTAssertEqual(moved.equipment.count, 3)
    }

    func testHorseWolfAndLlamaBodyEquipmentUsesTheSavedStackAndTheCorrectSchema() {
        let items: [(String, String, String)] = [
            ("horse", "ArmorItem", "diamond_horse_armor"), ("llama", "DecorItem", "red_carpet"), ("wolf", "body_armor_item", "wolf_armor"),
        ]
        for (id, key, item) in items {
            let stack: NBT = .compound(["id": .string("minecraft:" + item), "count": .int(1), "Foreign": .long(99)])
            let saddle: NBT = .compound(["id": .string("minecraft:saddle"), "Count": .byte(1)])
            let data: NBT = .compound(["id": .string("minecraft:" + id), key: stack, "SaddleItem": saddle])
            let value = WorldEntity(id: "minecraft:" + id, position: .zero, yaw: 0, data: data)
            let status = EntityStatus(entity: value, name: id)
            XCTAssertEqual(status.equipment.map(\.slot), [.body, .saddle])
            XCTAssertEqual(status.equipment.map(\.identifier), ["minecraft:" + item, "minecraft:saddle"])
            XCTAssertEqual(EntityEquipment(data).body, stack)
            XCTAssertEqual(value.data, data)
        }
    }

    func testModernEquipmentIsAuthoritativeAndDoesNotRepeatLegacyBodyOrSaddleFields() {
        let armor: NBT = .compound(["id": .string("minecraft:wolf_armor"), "count": .int(1)])
        let saddle: NBT = .compound(["id": .string("mod:saddle"), "count": .int(2)])
        let data: NBT = .compound([
            "id": .string("mod:wolf"), "equipment": .compound(["body": armor, "saddle": saddle]),
            "ArmorItem": armor, "DecorItem": armor, "body_armor_item": armor, "SaddleItem": saddle, "Saddle": .byte(1),
        ])
        let value = WorldEntity(id: "mod:wolf", position: .zero, yaw: 0, data: data)
        let status = EntityStatus(entity: value, name: "Wolf")
        XCTAssertEqual(status.equipment.map(\.slot), [.body, .saddle])
        XCTAssertEqual(status.equipment.last?.identifier, "mod:saddle")
        XCTAssertTrue(status.states.isEmpty)
        XCTAssertEqual(value.data, data)
        let cleared = WorldEntity(
            id: "minecraft:horse", position: .zero, yaw: 0, data: .compound(["equipment": .compound([:]), "ArmorItem": armor, "Saddle": .byte(1)]))
        XCTAssertTrue(EntityStatus(entity: cleared, name: "Horse").equipment.isEmpty)
        XCTAssertTrue(EntityStatus(entity: cleared, name: "Horse").states.isEmpty)
    }

    func testLegacySaddleFlagsDoNotInventItemStacksAndUnidentifiedSavedGearStaysVisible() {
        let pig = WorldEntity(id: "minecraft:pig", position: .zero, yaw: 0, data: .compound(["Saddle": .byte(1)]))
        let status = EntityStatus(entity: pig, name: "Pig")
        XCTAssertTrue(status.equipment.isEmpty)
        XCTAssertEqual(status.states.map(\.name), ["Saddled · saved flag"])
        let value = make([
            "body_armor_item": .compound(["count": .int(2), "Unknown": .long(99)]),
            "SaddleItem": .compound(["id": .string("minecraft:saddle"), "count": .int(0)]),
        ])
        XCTAssertEqual(value.equipment.count, 1)
        XCTAssertEqual(value.equipment.first?.slot, .body)
        XCTAssertNil(value.equipment.first?.identifier)
        XCTAssertTrue(value.detail.contains("Unidentified saved item"))
    }

    func testPlayerEquipmentUsesTheEntityKindAndNeverInventsTheSelectedHotbarSlot() {
        let item: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:bow"), "Count": .byte(1)])
        let helmet: NBT = .compound(["Slot": .byte(103), "id": .string("minecraft:iron_helmet"), "Count": .byte(1)])
        for selected in [nil, .int(-1), .int(9), .int(0)] as [NBT?] {
            var fields: [String: NBT] = ["Inventory": .list(type: 10, [item, helmet]), "Foreign": .long(99)]
            fields["SelectedItemSlot"] = selected
            let value = WorldEntity(id: "minecraft:player", position: .zero, yaw: 0, data: .compound(fields))
            let status = EntityStatus(entity: value, name: "Saved player")
            XCTAssertEqual(status.equipment.map(\.slot), selected == .int(0) ? [.mainhand, .head] : [.head])
            XCTAssertNil(status.health)
            XCTAssertNil(status.maximumHealth)
            XCTAssertEqual(value.data, .compound(fields))
        }
    }

    func testSavedItemContentsAndWorldEffectFactsDoNotFillInAbsentData() {
        let item = WorldEntity(
            id: "minecraft:item", position: .zero, yaw: 0,
            data: .compound([
                "Item": .compound(["id": .string("workshop:keepsake"), "count": .int(4), "Unknown": .long(99)])
            ]))
        XCTAssertEqual(ResourceKnowledge.entity(item).facts.first?.text, "workshop:keepsake ×4")
        let cloud = WorldEntity(id: "minecraft:area_effect_cloud", position: .zero, yaw: 0, data: .compound(["Radius": .float(2.5), "Duration": .int(200)]))
        XCTAssertEqual(ResourceKnowledge.entity(cloud).facts.map(\.text), ["2.5 blocks", "200 ticks"])
        let unknown = WorldEntity(id: cloud.id, position: .zero, yaw: 0, data: .compound([:]))
        XCTAssertTrue(ResourceKnowledge.entity(unknown).facts.isEmpty)
        let mod = WorldEntity(id: "workshop:cloud", position: .zero, yaw: 0, data: .compound(["Age": .int(-200)]))
        XCTAssertTrue(EntityStatus(entity: mod, name: "Cloud").states.isEmpty)
        XCTAssertEqual(ResourceKnowledge.entity(mod).facts.first?.text, "-200 ticks")
    }

    private func entity(_ fields: [String: NBT]) -> WorldEntity {
        WorldEntity(id: "minecraft:sheep", position: .zero, yaw: 0, data: .compound(fields))
    }

    private func make(_ fields: [String: NBT]) -> EntityStatus {
        EntityStatus(entity: entity(fields), name: "Saved sheep")
    }
}
