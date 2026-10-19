import Formats
import WorldModel
import Voxel
import XCTest

final class SurfacePlacementTests: XCTestCase {
    func testCrystalsEndRodsAndBudsFollowEverySurfaceAndExplicitStatesWin() throws {
        for name in ["amethyst_cluster","small_amethyst_bud","medium_amethyst_bud","large_amethyst_bud","end_rod"] {
            for direction in BlockDirection.allCases {
                let state = try SurfacePlacement.state("minecraft:"+name,on: .init(normal: direction))
                XCTAssertEqual(state.properties["facing"],direction.rawValue)
            }
        }
        let fixed = try SurfacePlacement.state("minecraft:amethyst_cluster[facing=down,waterlogged=true]",on: .init(normal: .east))
        XCTAssertEqual(fixed.properties["facing"],"down")
        XCTAssertEqual(fixed.properties["waterlogged"],"true")
    }

    func testTorchesSwitchBetweenFloorAndWallWithoutLosingOtherState() throws {
        for prefix in ["","redstone_","soul_"] {
            let floor = "minecraft:"+prefix+"torch",wall = "minecraft:"+prefix+"wall_torch"
            for direction in [BlockDirection.north,.south,.east,.west] {
                let state = try SurfacePlacement.state(floor,on: .init(normal: direction))
                XCTAssertEqual(state.name,wall)
                XCTAssertEqual(state.properties["facing"],direction.rawValue)
            }
            XCTAssertEqual(try SurfacePlacement.state(wall,on: .init(normal: .up)).name,floor)
            XCTAssertThrowsError(try SurfacePlacement.state(floor,on: .init(normal: .down)))
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:redstone_torch[lit=false]",on: .init(normal: .west)).properties["lit"],"false")
    }

    func testMountsSlabsGrainAndWallFamiliesUseValidSurfaceStates() throws {
        for name in ["lever","stone_button","oak_button"] {
            for (normal,face) in [(BlockDirection.up,"floor"),(.down,"ceiling"),(.east,"wall")] {
                XCTAssertEqual(try SurfacePlacement.state("minecraft:"+name,on: .init(normal: normal)).properties["face"],face)
            }
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_log",on: .init(normal: .west)).properties["axis"],"x")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_slab",on: .init(normal: .down)).properties["type"],"top")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_stairs",on: .init(normal: .west,upper: true)).properties["half"],"top")
        for block in ["oak_stairs","oak_door","oak_fence_gate","red_bed"] {
            XCTAssertEqual(try SurfacePlacement.state("minecraft:"+block,on: .init(normal: .west,heading: .east)).properties["facing"],"east")
        }
        XCTAssertEqual(try SurfacePlacement.state("minecraft:lantern",on: .init(normal: .down)).properties["hanging"],"true")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:oak_sign",on: .init(normal: .south)).name,"minecraft:oak_wall_sign")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:creeper_head",on: .init(normal: .east)).name,"minecraft:creeper_wall_head")
        XCTAssertEqual(try SurfacePlacement.state("minecraft:glow_lichen",on: .init(normal: .up)).properties["down"],"true")
        let catalog = try BlockCatalog.shared.get()
        for name in catalog.blocks.keys {
            for direction in BlockDirection.allCases {
                if direction == .down,["minecraft:torch","minecraft:wall_torch","minecraft:redstone_torch","minecraft:redstone_wall_torch","minecraft:soul_torch","minecraft:soul_wall_torch"].contains(name) { continue }
                let state = try SurfacePlacement.state(name,on: .init(normal: direction))
                XCTAssertEqual(try catalog.state(state.identifier),state)
            }
        }
    }
}
