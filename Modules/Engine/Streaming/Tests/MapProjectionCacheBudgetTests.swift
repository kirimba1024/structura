import Foundation
import MapsCore
import Meshing
import Streaming
import WorldModel
import XCTest

final class MapProjectionCacheBudgetTests: XCTestCase {
    func testEntityPayloadAndIconsCountAgainstTheFrameBudget() throws {
        let cache = MapProjectionCache(byteLimit: 1 << 20)
        let dependencies = DocumentDependencies(columns: [:], extent: nil)
        let first = try frame(at: 0)
        let second = try frame(at: 16)
        let firstGeometry = try XCTUnwrap(first.geometry)
        let secondGeometry = try XCTUnwrap(second.geometry)
        cache.remember(first, geometry: firstGeometry, dependencies: dependencies, sourceRevision: 0, historyRevision: 0)
        let hit = cache.frame(firstGeometry, dependencies: dependencies, sourceRevision: 0, historyRevision: 0)
        XCTAssertEqual(hit?.entities.first?.entity?.data, first.entities.first?.entity?.data)
        XCTAssertEqual(hit?.icons["pig"], first.icons["pig"])
        cache.remember(second, geometry: secondGeometry, dependencies: dependencies, sourceRevision: 0, historyRevision: 0)
        XCTAssertNil(cache.frame(firstGeometry, dependencies: dependencies, sourceRevision: 0, historyRevision: 0))
        XCTAssertNotNil(cache.frame(secondGeometry, dependencies: dependencies, sourceRevision: 0, historyRevision: 0))
        XCTAssertNil(cache.frame(secondGeometry, dependencies: dependencies, sourceRevision: 1, historyRevision: 0))
        XCTAssertNil(cache.frame(secondGeometry, dependencies: dependencies, sourceRevision: 0, historyRevision: 1))
    }

    private func frame(at x: Int) throws -> MapFrame {
        let point = BlockPosition(x: x, y: 0, z: 0)
        let geometry = MapGeometry(bounds: BlockSelection(point, point), projection: .top, mode: .projection, plane: 0)
        let root: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, Int32(x + 1)]),
            "Pos": .list(type: 6, [.double(Double(x)), .double(0), .double(0)]),
            "Foreign": .bytes(Data(repeating: UInt8(x), count: 600_000)),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [root])).first)
        return MapFrame(
            origin: point.column, width: 1, pixels: Data([1, 2, 3, 255]), loaded: 1, total: 1, geometry: geometry,
            depths: [0], entities: [MapEntity(name: "Pig", position: point, icon: "pig", entity: entity)],
            icons: ["pig": EntityIcon(width: 64, height: 64, pixels: [UInt8](repeating: 255, count: 64 * 64 * 4))], known: Data([1]))
    }
}
