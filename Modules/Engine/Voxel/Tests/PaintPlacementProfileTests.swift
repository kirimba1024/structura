import Formats
import Voxel
import WorldModel
import XCTest

final class PaintPlacementProfileTests: XCTestCase {
    func testAllSevenFloorHeadsUsePlayerYawAcrossSixteenRotations() throws {
        let catalog = try BlockCatalog.shared.get()
        let names = catalog.blocks.filter {
            ["minecraft:skull", "minecraft:player_head", "minecraft:wither_skull"].contains($0.value.type ?? "")
        }.keys.sorted()
        XCTAssertEqual(names.count, 7)
        for name in names {
            for step in 0..<16 {
                let angle = Double(step) * Double.pi / 8
                let surface = SurfacePlacement.Surface(normal: .up, look: SIMD3(-sin(angle), -0.5, cos(angle)))
                let state = try SurfacePlacement.state(name, on: surface)
                XCTAssertEqual(state.properties["rotation"], String(step), "\(name) · yaw segment \(step)")
                XCTAssertEqual(state.name, name)
                XCTAssertEqual(state.properties["powered"], "false")
            }
            XCTAssertEqual(
                try SurfacePlacement.state(name + "[rotation=5,powered=true]", on: .init(normal: .up, heading: .east)),
                try catalog.state(name + "[rotation=5,powered=true]"))
        }
    }

    func testDripleavesPotsAndCalibratedSensorsFollowVerifiedPlayerHeadings() throws {
        let catalog = try BlockCatalog.shared.get()
        let headings: [(BlockDirection, String, String)] = [
            (.north, "south", "north"), (.east, "west", "east"),
            (.south, "north", "south"), (.west, "east", "west"),
        ]
        for (identifier, opposite) in [
            ("small_dripleaf", true), ("big_dripleaf[tilt=partial]", true),
            ("decorated_pot[cracked=true]", false), ("calibrated_sculk_sensor[power=3]", false),
        ] {
            for (heading, away, toward) in headings {
                var expected = try catalog.state(identifier).properties
                expected["facing"] = opposite ? away : toward
                for normal in BlockDirection.allCases {
                    let state = try SurfacePlacement.state(identifier, on: .init(normal: normal, heading: heading))
                    XCTAssertEqual(state.properties, expected, "\(identifier) · \(normal) · \(heading)")
                }
            }
        }
    }

    func testAllFourRailsUseHeadingAndKeepExplicitCurvesSlopesAndWater() throws {
        for identifier in ["rail", "powered_rail", "detector_rail", "activator_rail"] {
            for (heading, shape) in [
                (BlockDirection.north, "north_south"), (.south, "north_south"),
                (.east, "east_west"), (.west, "east_west"),
            ] {
                for normal in BlockDirection.allCases {
                    let surface = SurfacePlacement.Surface(normal: normal, heading: heading)
                    let state = try SurfacePlacement.state(identifier, on: surface)
                    XCTAssertEqual(state.properties["shape"], shape, "\(identifier) · \(heading)")
                    XCTAssertEqual(state.properties["waterlogged"], "false")
                    let explicit = identifier + "[shape=ascending_south,waterlogged=true]"
                    XCTAssertEqual(try SurfacePlacement.state(explicit, on: surface), try BlockCatalog.resolve(explicit))
                }
            }
        }
        XCTAssertEqual(
            try SurfacePlacement.state("rail[shape=south_east]", on: .init(normal: .up, heading: .west)),
            try BlockCatalog.resolve("rail[shape=south_east]"))
    }

    func testPointedDripstoneUsesFloorOrCeilingAndKeepsExplicitDirection() throws {
        for (normal, direction) in [(BlockDirection.up, "up"), (.down, "down")] {
            for look in [SIMD3<Double>(1, -2, 0), SIMD3(0, 2, -1), SIMD3(-1, 0, 0)] {
                let surface = SurfacePlacement.Surface(normal: normal, look: look)
                let state = try SurfacePlacement.state("pointed_dripstone", on: surface)
                XCTAssertEqual(state.properties["vertical_direction"], direction)
                XCTAssertEqual(state.properties["thickness"], "tip")
                XCTAssertEqual(state.properties["waterlogged"], "false")
                for explicitDirection in ["up", "down"] {
                    let explicit = "pointed_dripstone[vertical_direction=\(explicitDirection),thickness=frustum,waterlogged=true]"
                    XCTAssertEqual(try SurfacePlacement.state(explicit, on: surface), try BlockCatalog.resolve(explicit))
                }
            }
        }
    }

    func testWallDripstoneUsesTheOppositeVerticalLookAndKeepsExplicitDirection() throws {
        let cases: [(SIMD3<Double>, String)] = [
            (SIMD3(1, 0.01, 0), "down"), (SIMD3(1, -0.01, 0), "up"),
            (SIMD3(0, 2, -1), "down"), (SIMD3(0, -2, -1), "up"), (SIMD3(-1, 0, 0), "up"), (SIMD3(0, -0.0, 1), "up"),
        ]
        for normal in [BlockDirection.north, .south, .east, .west] {
            for (look, expected) in cases {
                let surface = SurfacePlacement.Surface(normal: normal, look: look)
                let state = try SurfacePlacement.state("pointed_dripstone", on: surface)
                XCTAssertEqual(state.properties["vertical_direction"], expected)
                XCTAssertEqual(state.properties["thickness"], "tip")
                XCTAssertEqual(state.properties["waterlogged"], "false")
                for direction in ["up", "down"] {
                    let explicit = "pointed_dripstone[vertical_direction=\(direction),thickness=frustum,waterlogged=true]"
                    XCTAssertEqual(try SurfacePlacement.state(explicit, on: surface), try BlockCatalog.resolve(explicit))
                }
            }
        }
    }

    func testSurfaceIdentityDistinguishesShallowVerticalLookWithoutDependingOnItsMagnitude() {
        let upward = SurfacePlacement.Surface(normal: .east, look: SIMD3(-1, 0.01, 0))
        let downward = SurfacePlacement.Surface(normal: .east, look: SIMD3(-1, -0.01, 0))
        XCTAssertEqual(upward.heading, downward.heading)
        XCTAssertEqual(upward.direction, downward.direction)
        XCTAssertEqual(upward.rotation, downward.rotation)
        XCTAssertNotEqual(upward, downward)
        XCTAssertEqual(upward, .init(normal: .east, look: SIMD3(-2, 0.02, 0)))
        XCTAssertEqual(downward, .init(normal: .east, look: SIMD3(-1, -0.2, 0)))
        XCTAssertEqual(downward, .init(normal: .east, look: SIMD3(-1, 0, 0)))
    }

    func testCrafterUsesAllTwelveFrontAndTopOrientationsIncludingVerticalTwist() throws {
        let cases: [(SIMD3<Double>, String)] = [
            (SIMD3(0, 0, -1), "south_up"), (SIMD3(1, 0, 0), "west_up"),
            (SIMD3(0, 0, 1), "north_up"), (SIMD3(-1, 0, 0), "east_up"),
            (SIMD3(0, 4, -1), "down_south"), (SIMD3(1, 4, 0), "down_west"),
            (SIMD3(0, 4, 1), "down_north"), (SIMD3(-1, 4, 0), "down_east"),
            (SIMD3(0, -4, -1), "up_north"), (SIMD3(1, -4, 0), "up_east"),
            (SIMD3(0, -4, 1), "up_south"), (SIMD3(-1, -4, 0), "up_west"),
        ]
        XCTAssertEqual(Set(cases.map(\.1)), Set(try BlockCatalog.shared.get().blocks["minecraft:crafter"]?.properties["orientation"] ?? []))
        for (look, orientation) in cases {
            for normal in BlockDirection.allCases {
                let surface = SurfacePlacement.Surface(normal: normal, look: look)
                let state = try SurfacePlacement.state("crafter", on: surface)
                XCTAssertEqual(state.properties["orientation"], orientation, "\(normal) · \(look)")
                XCTAssertEqual(state.properties["crafting"], "false")
                XCTAssertEqual(state.properties["triggered"], "false")
                let explicit = "crafter[orientation=\(orientation),crafting=true,triggered=true]"
                XCTAssertEqual(
                    try SurfacePlacement.state(explicit, on: .init(normal: normal, look: -look)),
                    try BlockCatalog.resolve(explicit))
            }
        }
    }

    func testPlacementWithoutSurfaceAndExplicitFacingKeepExactCatalogStates() throws {
        for identifier in [
            "player_head", "small_dripleaf", "big_dripleaf", "decorated_pot", "calibrated_sculk_sensor",
            "rail", "powered_rail", "detector_rail", "activator_rail", "pointed_dripstone", "crafter",
        ] {
            XCTAssertEqual(try SurfacePlacement.state(identifier), try BlockCatalog.resolve(identifier))
        }
        for identifier in [
            "small_dripleaf[facing=east,half=upper,waterlogged=true]", "big_dripleaf[facing=west,tilt=full]",
            "decorated_pot[facing=south,waterlogged=true]", "calibrated_sculk_sensor[facing=north,power=7]",
        ] {
            for normal in BlockDirection.allCases {
                XCTAssertEqual(
                    try SurfacePlacement.state(identifier, on: .init(normal: normal, heading: .south)),
                    try BlockCatalog.resolve(identifier))
            }
        }
    }
}
