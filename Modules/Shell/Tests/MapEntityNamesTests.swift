import AppKit
import MapsCore
import Meshing
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MapEntityNamesTests: XCTestCase {
    func testNamesOffKeepsHoveredAndSelectedTitlesAndHidesOnlyBackgroundTitles() throws {
        let markers = makeMarkers()
        let before = markers.map { $0.entity.entity?.data }
        for scale in [1, 2] {
            let empty = try image(markers, all: false, scale: scale, name: "map-names-none")
            let active = try image(
                markers, all: false, selected: markers[0].entity.entity, hovered: markers[1].entity.entity,
                scale: scale, name: "map-names-active")
            let all = try image(markers, all: true, scale: scale, name: "map-names-all")
            for index in markers.indices {
                let band = CGRect(x: 0, y: markers[index].point.y - 45, width: 304, height: 31)
                XCTAssertEqual(white(empty, in: band), 0)
                XCTAssertGreaterThan(white(all, in: band), 10)
                if index < 2 { XCTAssertGreaterThan(white(active, in: band), 10) } else { XCTAssertEqual(white(active, in: band), 0) }
            }
        }
        XCTAssertEqual(markers.map { $0.entity.entity?.data }, before)
        XCTAssertEqual(markers.map(\.entity.name), ["Sheep", "ExampleUser", "example:unmapped"])
    }

    func testActiveTitleFollowsTheExactUUIDAcrossDataChangesAndDoesNotGuessByTypeOrPosition() throws {
        let markers = makeMarkers()
        let original = try XCTUnwrap(markers[0].entity.entity)
        let updated = WorldEntity(
            id: original.id, position: original.position, yaw: 0,
            data: .compound(["UUID": .ints([1, 2, 3, 0]), "Health": .float(7)]))
        let unrelated = WorldEntity(
            id: original.id, position: original.position, yaw: 0,
            data: .compound(["UUID": .ints([1, 2, 3, 99]), "Health": .float(7)]))
        let band = CGRect(x: 0, y: markers[0].point.y - 45, width: 304, height: 31)
        XCTAssertGreaterThan(white(try image(markers, all: false, selected: updated), in: band), 10)
        XCTAssertEqual(white(try image(markers, all: false, selected: unrelated), in: band), 0)
        XCTAssertGreaterThan(white(try image(markers, all: false, hovered: updated), in: band), 10)
        XCTAssertEqual(white(try image(markers, all: false, hovered: unrelated), in: band), 0)
    }

    func testLongActiveNameStaysBelowAnExcludedToolbarAtTheMapEdge() throws {
        let entity = try XCTUnwrap(makeMarkers()[0].entity.entity)
        let marker = MapMarkerLayout.Marker(
            entity: MapEntity(
                name: "An unusually long saved creature name at the map edge",
                position: .zero, entity: entity), point: CGPoint(x: 1, y: 2))
        let bar = CGRect(x: 0, y: 0, width: 304, height: 48)
        for scale in [1, 2] {
            let bitmap = try image([marker], all: false, selected: entity, scale: scale, excluding: [bar], name: "map-name-edge")
            XCTAssertEqual(white(bitmap, in: bar), 0)
            XCTAssertGreaterThan(white(bitmap, in: CGRect(x: 4, y: 48, width: 296, height: 100)), 10)
        }
    }

    private func makeMarkers() -> [MapMarkerLayout.Marker] {
        zip(["Sheep", "ExampleUser", "example:unmapped"], ["minecraft:sheep", "minecraft:player", "example:unmapped"])
            .enumerated().map { index, pair in
                let entity = WorldEntity(
                    id: pair.1, position: SIMD3(16, 13, 12 + Double(index) * 12), yaw: 0,
                    data: .compound(["UUID": .ints([1, 2, 3, Int32(index)]), "Health": .float(16)]))
                return MapMarkerLayout.Marker(
                    entity: MapEntity(name: pair.0, position: .init(x: 16, y: 13, z: 12 + index * 12), entity: entity),
                    point: CGPoint(x: 152, y: CGFloat(80 + index * 70)))
            }
    }

    private func image(
        _ markers: [MapMarkerLayout.Marker], all: Bool, selected: WorldEntity? = nil, hovered: WorldEntity? = nil,
        scale: Int = 1, excluding: [CGRect] = [], name: String? = nil
    ) throws -> NSBitmapImageRep {
        let size = CGSize(width: 304, height: 280)
        let view = Canvas { context, _ in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            MapMarkerLayout.drawNames(markers, all: all, selected: selected, hovered: hovered, size: size, excluding: excluding, context: &context)
        }.frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 304 * scale, pixelsHigh: 280 * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let name, let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + "-\(scale)x.png"))
        }
        return bitmap
    }

    private func white(_ bitmap: NSBitmapImageRep, in rect: CGRect) -> Int {
        let scale = CGFloat(bitmap.pixelsWide) / 304
        var count = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if min(color.redComponent, color.greenComponent, color.blueComponent) > 0.9 { count += 1 }
            }
        }
        return count
    }
}
