import Formats
import Voxel
import WorldModel
import XCTest

final class BlockStateTransformTests: XCTestCase {
    func testAllCatalogSlabsRejectUnrepresentableTiltsAndDoubleSlabsRemainRotatable() throws {
        let catalog = try BlockCatalog.shared.get()
        let allowed = catalog.blocks.mapValues { $0.properties.mapValues(Set.init) }
        let slabs = catalog.blocks.filter { Set($0.value.properties["type"] ?? []) == ["top", "bottom", "double"] }
        XCTAssertGreaterThan(slabs.count, 30)
        for (name, definition) in slabs {
            for type in ["bottom", "top", "double"] {
                var properties = definition.defaults
                properties["type"] = type
                let state = BlockState(name: name, properties: properties)
                let value = BlockClipboard(dataVersion: catalog.dataVersion, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: [])
                XCTAssertEqual(try value.supportedRotationAxes(allowed: allowed), type == "double" ? Set(BlockAxis.allCases) : [.y], state.identifier)
                for axis in [BlockAxis.x, .z] {
                    if type == "double" {
                        XCTAssertEqual(try value.transformed(.init(axis: axis, mirror: false), allowed: allowed).palette, [state])
                    } else {
                        XCTAssertThrowsError(try value.transformed(.init(axis: axis, mirror: false), allowed: allowed), state.identifier)
                    }
                }
                let flipped = try BlockTransform(axis: .y, mirror: true).state(state, allowed: allowed[name]!)
                XCTAssertEqual(flipped.properties["type"], type == "double" ? "double" : type == "bottom" ? "top" : "bottom")
                XCTAssertEqual(try BlockTransform(axis: .y, mirror: true).state(flipped, allowed: allowed[name]!), state)
            }
        }
    }

    func testVerticalDirectionsAndHangingUseTheTransformedBasisAcrossAllCatalogFamilies() throws {
        let catalog = try BlockCatalog.shared.get()
        for key in ["vertical_direction", "hanging"] {
            let definitions = catalog.blocks.filter { $0.value.properties[key] != nil }
            XCTAssertFalse(definitions.isEmpty)
            for (name, definition) in definitions {
                for value in definition.properties[key]! {
                    var properties = definition.defaults
                    properties[key] = value
                    let state = BlockState(name: name, properties: properties)
                    let allowed = definition.properties.mapValues(Set.init)
                    for axis in [BlockAxis.x, .z] {
                        XCTAssertThrowsError(try BlockTransform(axis: axis, mirror: false).state(state, allowed: allowed), state.identifier)
                    }
                    XCTAssertEqual(try BlockTransform(axis: .y, mirror: false).state(state, allowed: allowed), state)
                    let reflected = try BlockTransform(axis: .y, mirror: true).state(state, allowed: allowed)
                    XCTAssertEqual(reflected.properties[key], key == "hanging" ? value == "true" ? "false" : "true" : value == "up" ? "down" : "up")
                    XCTAssertEqual(try BlockTransform(axis: .y, mirror: true).state(reflected, allowed: allowed), state)
                }
            }
        }
    }

    func testUnsupportedVerticalPlacementIsRejectedWithoutDependingOnABlockName() throws {
        let allowed = ["type": Set(["top", "bottom", "double"])]
        let state = BlockState(name: "example:vertical_shape", properties: ["type": "bottom"])
        XCTAssertThrowsError(try BlockTransform(axis: .x, mirror: false).state(state, allowed: allowed))
        XCTAssertEqual(try BlockTransform(axis: .y, mirror: true).state(state, allowed: allowed).properties["type"], "top")
    }
}
