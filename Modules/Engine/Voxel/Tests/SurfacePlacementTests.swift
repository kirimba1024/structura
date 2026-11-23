import Formats
import Voxel
import WorldModel
import XCTest

final class SurfacePlacementTests: XCTestCase {
    func testReplacingPairedPlantsChecksBoundsAndBlockDataAndKeepsTheirWater() throws {
        let lower = BlockPosition(x: -1, y: 15, z: -1)
        let upper = lower + SIMD3(0, 1, 0)
        let address = lower.column
        for name in ["tall_grass", "tall_seagrass"] {
            var sections: [Int: SectionPage] = [:]
            for (point, half) in [(lower, "lower"), (upper, "upper")] {
                var indices = [UInt16](repeating: 0, count: 4096)
                indices[point.index] = 1
                sections[point.section] = SectionPage(
                    y: point.section, palette: [.air, try BlockCatalog.resolve(name + "[half=" + half + "]")], indices: indices)
            }
            let column = ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
            let edit = RegionEdit(selection: BlockSelection(lower, lower), state: try BlockCatalog.resolve("stone"), cells: [lower])
            let complete = try SurfacePlacement.clearingReplacedPlants(edit, columns: [address: column], allowed: { _ in true })
            XCTAssertEqual(complete.cells, [lower, upper])
            XCTAssertEqual(complete.pattern?.state(at: upper).name, name == "tall_seagrass" ? "minecraft:water" : "minecraft:air")
            XCTAssertThrowsError(try SurfacePlacement.clearingReplacedPlants(edit, columns: [address: column], allowed: { $0 != upper }))
            var protected = column
            protected.blockEntities = [BlockEntity(position: upper, data: .compound(["id": .string("example:keep"), "foreign": .long(99)]))]
            XCTAssertThrowsError(try SurfacePlacement.clearingReplacedPlants(edit, columns: [address: protected], allowed: { _ in true }))
            XCTAssertThrowsError(try SurfacePlacement.clearingReplacedPlants(edit, columns: [:], allowed: { _ in true }))
        }
    }

    func testReplaceableTargetsKeepSnowLayersSelfReplacementAndUnknownBlocksDistinct() throws {
        for name in ["short_grass", "fern", "water", "tall_grass[half=lower]"] {
            XCTAssertTrue(try SurfacePlacement.canReplace(BlockCatalog.resolve(name), with: ["minecraft:stone"]))
        }
        for layers in 1...8 {
            XCTAssertEqual(try SurfacePlacement.canReplace(BlockCatalog.resolve("snow[layers=\(layers)]")), layers == 1)
        }
        XCTAssertFalse(try SurfacePlacement.canReplace(BlockCatalog.resolve("short_grass"), with: ["minecraft:short_grass"]))
        XCTAssertFalse(try SurfacePlacement.canReplace(BlockState(name: "example:short_grass", properties: [:])))
        XCTAssertFalse(try SurfacePlacement.canReplace(BlockCatalog.resolve("stone")))
    }

    func testPaintLeavesArePersistentUnlessExplicitlyOverridden() throws {
        let catalog = try BlockCatalog.shared.get()
        let leaves = catalog.blocks.filter { $0.value.properties["persistent"] != nil }.keys.sorted()
        XCTAssertEqual(leaves.count, 10)
        for name in leaves {
            let defaults = try catalog.state(name)
            XCTAssertEqual(defaults.properties["persistent"], "false")
            var expected = defaults.properties
            expected["persistent"] = "true"
            XCTAssertEqual(try SurfacePlacement.state(name), BlockState(name: name, properties: expected))
            for direction in BlockDirection.allCases {
                XCTAssertEqual(try SurfacePlacement.state(name, on: .init(normal: direction)), BlockState(name: name, properties: expected))
            }
            let explicit = name + "[persistent=false,distance=2,waterlogged=true]"
            XCTAssertEqual(try SurfacePlacement.state(explicit), try catalog.state(explicit))
            XCTAssertEqual(try SurfacePlacement.state(explicit, on: .init(normal: .west)), try catalog.state(explicit))
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:stone"), try catalog.state("minecraft:stone"))
        XCTAssertThrowsError(try SurfacePlacement.state("minecraft:oak_leaves[persistent=maybe]"))
    }

    func testMountedFamiliesFollowFacesAndKeepSelectedFloorHeadings() throws {
        let opposite: [BlockDirection: BlockDirection] = [.up: .down, .down: .up, .north: .south, .south: .north, .east: .west, .west: .east]
        for normal in BlockDirection.allCases {
            for heading in [BlockDirection.north, .east, .south, .west] {
                let surface = SurfacePlacement.Surface(normal: normal, heading: heading)
                let horizontal = normal != .up && normal != .down
                var expected: [String: BlockDirection] = [
                    "hopper": horizontal ? opposite[normal]! : .down,
                    "bell": horizontal ? opposite[normal]! : .north, "amethyst_cluster": normal, "end_rod": normal,
                ]
                for name in ["lever", "stone_button", "grindstone"] { expected[name] = horizontal ? normal : .north }
                if horizontal {
                    expected["cocoa"] = opposite[normal]!
                } else {
                    XCTAssertThrowsError(try SurfacePlacement.state("minecraft:cocoa", on: surface))
                }
                for (name, facing) in expected {
                    XCTAssertEqual(
                        try SurfacePlacement.state("minecraft:" + name, on: surface).properties["facing"], facing.rawValue, "\(name) · \(normal) · \(heading)")
                }
            }
        }
    }

    func testAllAxisBlocksKeepDefaultAndExplicitAxesAcrossFacesAndLooks() throws {
        let catalog = try BlockCatalog.shared.get()
        let names = catalog.blocks.filter { $0.value.properties["axis"] != nil }.keys.sorted()
        XCTAssertTrue(names.contains("minecraft:oak_wood"))
        XCTAssertTrue(names.contains("minecraft:oak_log"))
        for name in names {
            let identifiers = [name] + (catalog.blocks[name]?.properties["axis"] ?? []).map { name + "[axis=" + $0 + "]" }
            for identifier in identifiers {
                let expected = try catalog.state(identifier)
                for normal in BlockDirection.allCases {
                    for look in [SIMD3<Double>(0.8, -0.2, 0.3), SIMD3(-0.1, 0.9, -0.2)] {
                        XCTAssertEqual(try SurfacePlacement.state(identifier, on: .init(normal: normal, upper: true, look: look)), expected, identifier)
                    }
                }
            }
        }
    }

    func testStandaloneDirectionalBlocksKeepSelectedStatesAcrossFacesAndLooks() throws {
        let identifiers = [
            "observer", "piston", "sticky_piston", "dispenser", "dropper", "barrel", "command_block", "anvil",
            "oak_stairs", "oak_door", "red_bed", "oak_fence_gate", "campfire", "soul_campfire", "chest", "furnace", "beehive", "stonecutter",
            "oak_slab", "oak_slab[type=top,waterlogged=true]", "oak_stairs[facing=east,half=top,shape=inner_left]",
            "observer[facing=up]", "piston[facing=south,extended=true]", "chest[facing=west,type=single,waterlogged=true]",
            "anvil[facing=east]", "oak_door[facing=west,half=upper,hinge=right]", "red_bed[facing=east,part=head]",
        ]
        for identifier in identifiers {
            let expected = try BlockCatalog.resolve(identifier)
            for normal in BlockDirection.allCases {
                for heading in [BlockDirection.north, .east, .south, .west] {
                    XCTAssertEqual(
                        try SurfacePlacement.state(identifier, on: .init(normal: normal, heading: heading, upper: true)), expected,
                        "\(identifier) · \(normal) · \(heading)")
                }
            }
        }
        for name in ["lever", "stone_button", "grindstone", "bell"] {
            for normal in [BlockDirection.up, .down] {
                let identifier = name + "[facing=east]"
                let state = try SurfacePlacement.state(identifier, on: .init(normal: normal, heading: .west))
                XCTAssertEqual(state.properties["facing"], "east")
            }
        }
    }

    func testCatalogMountVariantsRejectUnsupportedFacesAndKeepSelectedRotation() throws {
        for name in ["oak_sign", "oak_wall_sign", "red_banner", "red_wall_banner", "piglin_head", "piglin_wall_head"] {
            XCTAssertThrowsError(try SurfacePlacement.state("minecraft:" + name, on: .init(normal: .down)))
        }
        for name in ["oak_hanging_sign", "oak_wall_hanging_sign"] {
            XCTAssertThrowsError(try SurfacePlacement.state("minecraft:" + name, on: .init(normal: .up)))
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:piglin_head", on: .init(normal: .west)).name, "minecraft:piglin_wall_head")
        for step in 0..<16 {
            let yaw = Double(step) * Double.pi / 8
            let look = SIMD3(-sin(yaw), 0, cos(yaw))
            for name in ["oak_sign", "red_banner"] {
                let state = try SurfacePlacement.state("minecraft:" + name, on: .init(normal: .up, look: look))
                XCTAssertEqual(state.properties["rotation"], "0", name)
                let explicit = "minecraft:" + name + "[rotation=\(step)]"
                XCTAssertEqual(try SurfacePlacement.state(explicit, on: .init(normal: .up, look: look)), try BlockCatalog.resolve(explicit))
            }
        }
        let first = SurfacePlacement.Surface(normal: .up, look: SIMD3(0, 0, 1))
        let tinyChange = SurfacePlacement.Surface(normal: .up, look: SIMD3(0.001, 0.001, 1))
        XCTAssertEqual(first, tinyChange)
    }

    func testCrystalsEndRodsAndBudsFollowEverySurfaceAndExplicitStatesWin() throws {
        for name in ["amethyst_cluster", "small_amethyst_bud", "medium_amethyst_bud", "large_amethyst_bud", "end_rod"] {
            for direction in BlockDirection.allCases {
                let state = try SurfacePlacement.state("minecraft:" + name, on: .init(normal: direction))
                XCTAssertEqual(state.properties["facing"], direction.rawValue)
            }
        }
        let fixed = try SurfacePlacement.state("minecraft:amethyst_cluster[facing=down,waterlogged=true]", on: .init(normal: .east))
        XCTAssertEqual(fixed.properties["facing"], "down")
        XCTAssertEqual(fixed.properties["waterlogged"], "true")
    }

    func testTorchesSwitchBetweenFloorAndWallWithoutLosingOtherState() throws {
        for prefix in ["", "redstone_", "soul_"] {
            let floor = "minecraft:" + prefix + "torch"
            let wall = "minecraft:" + prefix + "wall_torch"
            for direction in [BlockDirection.north, .south, .east, .west] {
                let state = try SurfacePlacement.state(floor, on: .init(normal: direction))
                XCTAssertEqual(state.name, wall)
                XCTAssertEqual(state.properties["facing"], direction.rawValue)
            }
            XCTAssertEqual(try SurfacePlacement.state(wall, on: .init(normal: .up)).name, floor)
            XCTAssertThrowsError(try SurfacePlacement.state(floor, on: .init(normal: .down)))
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:redstone_torch[lit=false]", on: .init(normal: .west)).properties["lit"], "false")
    }

    func testMountsAndWallFamiliesUseValidSurfaceStatesWithoutRotatingStandaloneBlocks() throws {
        for name in ["lever", "stone_button", "oak_button"] {
            for (normal, face) in [(BlockDirection.up, "floor"), (.down, "ceiling"), (.east, "wall")] {
                XCTAssertEqual(try SurfacePlacement.state("minecraft:" + name, on: .init(normal: normal)).properties["face"], face)
            }
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_log", on: .init(normal: .west)).properties["axis"], "y")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_slab", on: .init(normal: .down)).properties["type"], "bottom")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_stairs", on: .init(normal: .west, upper: true)).properties["half"], "bottom")
        for block in ["oak_stairs", "oak_door", "oak_fence_gate", "red_bed"] {
            XCTAssertEqual(try SurfacePlacement.state("minecraft:" + block, on: .init(normal: .west, heading: .east)).properties["facing"], "north")
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:lantern", on: .init(normal: .down)).properties["hanging"], "true")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_sign", on: .init(normal: .south)).name, "minecraft:oak_wall_sign")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:creeper_head", on: .init(normal: .east)).name, "minecraft:creeper_wall_head")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:glow_lichen", on: .init(normal: .up)).properties["down"], "true")
        let catalog = try BlockCatalog.shared.get()
        for name in catalog.blocks.keys {
            for direction in BlockDirection.allCases {
                let mount = direction == .up ? "floor" : direction == .down ? "ceiling" : "wall"
                if let variants = catalog.blocks[name]?.variants, variants[mount] == nil {
                    XCTAssertThrowsError(try SurfacePlacement.state(name, on: .init(normal: direction)), name)
                    continue
                }
                if catalog.blocks[name]?.type == "minecraft:cocoa", direction == .up || direction == .down {
                    XCTAssertThrowsError(try SurfacePlacement.state(name, on: .init(normal: direction)), name)
                    continue
                }
                let state = try SurfacePlacement.state(name, on: .init(normal: direction))
                XCTAssertEqual(try catalog.state(state.identifier), state)
            }
        }
    }
}
