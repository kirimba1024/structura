import AppKit
import Assets
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import DataUI

@MainActor final class EntityReferenceUITests: XCTestCase {
    func testSavedHealthUsesOneCompactHeartRowWithoutInventingMaximumOrRepeatingTheFact() async throws {
        for (health, maximum, expected) in [
            (Float(40), nil, "20 hearts · 40 HP"), (39, Double(60), "19.5 hearts · 39 / 60 HP"), (200, nil, "100 hearts · 200 HP"),
        ] {
            var data: [String: NBT] = [
                "id": .string("minecraft:enderman"), "Health": .float(health),
                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            ]
            if let maximum { data["attributes"] = .list(type: 10, [.compound(["id": .string("minecraft:max_health"), "base": .double(maximum)])]) }
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(data)])).first)
            let host = NSHostingView(
                rootView: ResourceEntityFacts(entity: entity).frame(width: 304, height: 80, alignment: .topLeading).background(Appearance.paper).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: 304, height: 80)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            func targets(_ view: NSView) -> [HoverHintTarget] {
                (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
            }
            let healthHints = targets(host).filter { $0.accessibilityHelp()?.hasPrefix("Health\n") == true }
            XCTAssertEqual(healthHints.count, 1)
            let row = try XCTUnwrap(healthHints.first)
            XCTAssertTrue(row.accessibilityHelp()?.contains(expected) == true)
            XCTAssertFalse(row.accessibilityHelp()?.contains("This creature's health") == true)
            let frame = row.convert(row.bounds, to: host)
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, 304)
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertEqual(entity.data, .compound(data))
        }
    }
}
