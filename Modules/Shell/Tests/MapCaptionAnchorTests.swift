import AppKit
import Assets
import CoreText
import DataUI
import Formats
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MapCaptionAnchorTests: XCTestCase {
    func testShortCreatureNamesStayWholeAndTheirCenterAnchorsTheCaptionInsteadOfTheEntireRow() throws {
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 500)
        let target = CGRect(x: 386, y: 236, width: 28, height: 28)
        for name in ["Parrot", "Creeper", "Goat"] {
            let entity = WorldEntity(
                id: "minecraft:" + name.lowercased(), position: .zero, yaw: 0,
                data: .compound([
                    "Health": .float(20), "attributes": .list(type: 10, [.compound(["id": .string("minecraft:max_health"), "base": .double(20)])]),
                    "active_effects": .list(type: 10, ["poison", "speed"].map { .compound(["id": .string("minecraft:" + $0), "duration": .int(200)]) }),
                    "equipment": .compound(["mainhand": .compound(["id": .string("minecraft:bow"), "count": .int(1)])]),
                ]))
            let status = EntityStatus(entity: entity, name: name, belowSurface: 12)
            let frame = try XCTUnwrap(EntityStatusPlacement.frame(target: target, status: status, in: bounds, maximumGap: 32))
            let layout = EntityStatusLayout(status, width: frame.width)
            let text = NSHostingView(rootView: Text(name).font(Appearance.body).fixedSize())
            text.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(layout.nameWidth, text.fittingSize.width, name)
            XCTAssertEqual(frame.minX + layout.nameWidth / 2, target.midX, accuracy: 1, name)
            XCTAssertFalse(frame.intersects(target))
            XCTAssertTrue(bounds.contains(frame))
            XCTAssertLessThanOrEqual(target.minY - frame.maxY, 32)
        }
    }

    func testACompactMapKeepsTheFullNameAndDoesNotSendTheCaptionToADistantFreeCorner() throws {
        let status = EntityStatus(
            entity: WorldEntity(id: "minecraft:creeper", position: .zero, yaw: 0, data: .compound(["Health": .float(20)])), name: "Creeper", belowSurface: 12)
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 300)
        let target = CGRect(x: 146, y: 126, width: 28, height: 28)
        let rect = try XCTUnwrap(EntityStatusPlacement.frame(target: target, status: status, in: bounds, maximumGap: 32))
        let layout = EntityStatusLayout(status, width: rect.width)
        XCTAssertGreaterThanOrEqual(rect.width, EntityStatusLayout.minimumWidth(status))
        XCTAssertEqual(rect.minX + layout.nameWidth / 2, target.midX, accuracy: 4)
        let blocked = CGRect(x: 0, y: 0, width: 320, height: 220)
        XCTAssertNil(
            EntityStatusPlacement.frame(target: CGRect(x: 146, y: 36, width: 28, height: 28), status: status, in: bounds, excluding: [blocked], maximumGap: 32))
        let sides = [CGRect(x: 0, y: 0, width: 800, height: 132), CGRect(x: 0, y: 168, width: 800, height: 232), CGRect(x: 316, y: 0, width: 484, height: 400)]
        XCTAssertNil(
            EntityStatusPlacement.frame(
                target: CGRect(x: 286, y: 136, width: 28, height: 28), status: status, in: CGRect(x: 0, y: 0, width: 800, height: 400), excluding: sides,
                maximumGap: 32))
    }

    func testDetailsActionAppearsOnlyForHiddenStatusAndCountsIt() {
        let cow = WorldEntity(id: "minecraft:cow", position: .zero, yaw: 0, data: .compound(["Health": .float(10)]))
        for depth in [nil, 12] as [Int?] {
            let status = EntityStatus(entity: cow, name: "Cow", belowSurface: depth)
            let layout = EntityStatusLayout(status, width: 304)
            XCTAssertEqual(layout.detailsWidth, 0)
            XCTAssertEqual(layout.omitted, 0)
        }
        let skeleton = WorldEntity(
            id: "minecraft:skeleton", position: .zero, yaw: 0,
            data: .compound(["Health": .float(20), "equipment": .compound(["mainhand": .compound(["id": .string("minecraft:bow"), "count": .int(1)])])]))
        let armed = EntityStatusLayout(EntityStatus(entity: skeleton, name: "Skeleton", belowSurface: 127), width: 304)
        XCTAssertEqual(armed.equipment, 1)
        XCTAssertEqual(armed.detailsWidth, 0)
        for (count, hidden) in [(1, 0), (3, 0), (4, 1)] {
            let affected = WorldEntity(
                id: cow.id, position: cow.position, yaw: 0,
                data: .compound([
                    "Health": .float(10),
                    "active_effects": .list(
                        type: 10,
                        ["poison", "speed", "glowing", "regeneration"].prefix(count).map {
                            .compound(["id": .string("minecraft:" + $0), "duration": .int(200)])
                        }),
                ]))
            let layout = EntityStatusLayout(EntityStatus(entity: affected, name: "Cow"), width: 304)
            XCTAssertEqual(layout.effects, count - hidden, "\(count) effects")
            XCTAssertEqual(layout.omitted, hidden, "\(count) effects")
            XCTAssertEqual(layout.detailsWidth > 0, hidden > 0, "\(count) effects")
        }
    }

    func testSelectedAndHoveredCaptionsKeepTheirOwnUUIDAndFollowTheSamePanZoomMarkersInDensity() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:parrot")
        defer { fixture.remove() }
        var value = fixture.value
        guard case .compound(var data)? = value.entities?.first else { return XCTFail("Expected the saved bird") }
        data["Health"] = .float(10)
        value.entities?[0] = .compound(data)
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selected = try XCTUnwrap(try WorldEntity.read(.list(type: 10, value.entities ?? [])).first)
        let position = selected.position + SIMD3(8, 0, 0)
        let hovered = WorldEntity(
            id: "minecraft:creeper", position: position, yaw: 0,
            data: .compound([
                "UUID": .ints([9, 8, 7, 6]), "Health": .float(20), "Pos": .list(type: 6, [.double(position.x), .double(position.y), .double(position.z)]),
            ]))
        let maps = session.maps
        let previous = session.maps.creatures
        maps.creatures = .icons
        defer { maps.creatures = previous }
        editing.select(selected)
        await editing.waitForSelection()
        let entities = try [selected, hovered].map {
            MapEntity(name: $0 == selected ? "Parrot" : "Creeper", position: try BlockPosition.containing($0.position), entity: $0)
        }
        let nearby = (0..<400).map { MapEntity(name: "Nearby", position: .init(x: $0 % 20 - 8, y: 1, z: $0 / 20 - 8)) }
        let canvas = MapCanvas(session: session, frame: nil, image: nil, projection: .top, usesMetal: false)
        let size = CGSize(width: 800, height: 500)
        for span in [32.0, 48, 64] {
            for pan in [0.0, 4] {
                let region = MapViewRegion(center: selected.position + SIMD3(pan, 0, pan / 2), span: span, projection: .top)
                let markers = MapMarkerLayout.visible(entities + nearby, region: region, size: size, icons: true, selected: selected)
                let cards = canvas.statusCards(markers, hovered: hovered, size: size, excluding: [])
                XCTAssertEqual(cards.count, 2)
                XCTAssertTrue(cards.first?.selected == true)
                for card in cards {
                    let marker = try XCTUnwrap(markers.first { MapMarkerLayout.same($0.entity.entity, card.entity) })
                    XCTAssertEqual(card.target.midX, marker.point.x)
                    XCTAssertEqual(card.target.midY, marker.point.y)
                    XCTAssertEqual(card.status.name, card.selected ? "Parrot" : "Creeper")
                    XCTAssertEqual(card.status.health, card.selected ? 10 : 20)
                    XCTAssertFalse(card.rect.intersects(card.target))
                    for other in cards where !MapMarkerLayout.same(other.entity, card.entity) {
                        XCTAssertFalse(card.rect.intersects(other.rect))
                        XCTAssertFalse(card.rect.intersects(other.target))
                    }
                }
                XCTAssertEqual(canvas.statusCards(markers, hovered: selected, size: size, excluding: []).count, 1)
                let unrelated = WorldEntity(id: selected.id, position: selected.position, yaw: 0, data: .compound(["UUID": .ints([9, 9, 9, 9])]))
                XCTAssertEqual(canvas.statusCards(markers, hovered: unrelated, size: size, excluding: []).count, 1)
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }
}
