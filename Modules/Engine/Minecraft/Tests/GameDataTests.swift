import XCTest

@testable import Minecraft

final class GameDataTests: XCTestCase {
    func testWorldBoundsIncludeLowerHeightAndRejectOverflowAndNonFiniteValues() {
        XCTAssertTrue(WorldLimits.contains(x: -30_000_000, y: -2048, z: 30_000_000))
        XCTAssertTrue(WorldLimits.contains(x: 0, y: 2047, z: 0))
        XCTAssertFalse(WorldLimits.contains(x: Int.min, y: 0, z: Int.max))
        XCTAssertFalse(WorldLimits.contains(x: 0, y: 2048, z: 0))
        XCTAssertFalse(WorldLimits.contains(x: 0, y: -2049, z: 0))
        XCTAssertFalse(WorldLimits.contains(x: Double.nan, y: 0, z: 0))
        XCTAssertFalse(WorldLimits.contains(x: 0, y: Double.infinity, z: 0))
        XCTAssertFalse(WorldLimits.contains(x: 30_000_000.5, y: 0, z: 0))
    }

    func testIdentifierRetainsNamespaceAndRemovesOnlyMinecraftPrefix() {
        XCTAssertEqual(ResourceIdentifier("stone").identifier, "minecraft:stone")
        XCTAssertEqual(ResourceIdentifier("mod:stone").namespace, "mod")
        XCTAssertEqual("minecraft:stone".minecraftPath, "stone")
        XCTAssertEqual("mod:stone".minecraftPath, "mod:stone")
        XCTAssertEqual("minecraftish:stone".minecraftPath, "minecraftish:stone")
    }

    func testBlockAndEntityContainersKeepDifferentClassification() {
        XCTAssertEqual(ContainerSchema.capacity(for: "minecraft:crafter"), 9)
        XCTAssertEqual(ContainerSchema.capacity(for: "minecraft:chest"), 27)
        XCTAssertEqual(ContainerSchema.capacity(for: "minecraft:hopper_minecart"), 5)
        XCTAssertTrue(ContainerSchema.isBlock(identifier: "minecraft:hopper"))
        XCTAssertFalse(ContainerSchema.isBlock(identifier: "minecraft:hopper_minecart"))
        XCTAssertNil(ContainerSchema.capacity(for: "mod:unknown"))
    }
    func testCreatureFamiliesRetainNamespaceAndUnknownMarkerRules() {
        XCTAssertTrue(CreatureFamily.all.matches(nil, value: ""))
        XCTAssertTrue(CreatureFamily.hostile.matches("minecraft:zombie", value: ""))
        XCTAssertFalse(CreatureFamily.hostile.matches("mod:zombie", value: ""))
        XCTAssertTrue(CreatureFamily.specific.matches("mod:zombie", value: "mod:zombie"))
        XCTAssertTrue(CreatureFamily.neutral.matches("minecraft:bee", value: ""))
    }

}
