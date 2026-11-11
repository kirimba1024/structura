import AppKit
import Diagnostics
import Formats
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EntityStatusPerformanceTests: XCTestCase {
    func testPreparedSelectionReachesADenseMapFrameWithoutNewReadsOrRetainedCards() async throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { throw XCTSkip("Explicit dense map HUD measurement") }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        var value = fixture.value
        value.entities = value.entities?.enumerated().map { index, data in
            guard case .compound(var fields) = data else { return data }
            fields["Health"] = .float(index == 0 ? 40 : 6)
            fields["CustomName"] = .string("Saved cow \(index)")
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selected = try WorldEntity.read(.list(type: 10, try XCTUnwrap(value.entities)))
        XCTAssertEqual(selected.count, 2)
        session.maps.shown = true
        session.maps.names = false
        session.maps.radius = 1.5
        session.maps.creatures = .icons
        session.maps.pinnedCenter = SIMD3(16, 0, 16)
        var markers = (0..<20000).map { index in
            let position = BlockPosition(x: index % 32, y: 1, z: index / 32 % 32)
            let entity = WorldEntity(
                id: "minecraft:cow", position: position.vector, yaw: 0,
                data: .compound(["UUID": .ints([9, 8, 7, Int32(index)]), "Health": .float(8)]))
            return MapEntity(name: "Background cow", position: position, entity: entity)
        }
        markers += selected.enumerated().map { index, entity in
            MapEntity(name: "Saved cow \(index)", position: .init(x: 2, y: 1, z: 2), entity: entity)
        }
        let frame = MapFrame(origin: .init(x: 0, z: 0), width: 64, pixels: Data(count: 64 * 64 * 4), loaded: 1, total: 1, entities: markers)
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.frame = CGRect(x: 0, y: 0, width: 640, height: 640)
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 640, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = host.bounds.size
        var baseline: [Double] = []
        var status: [Double] = []
        var memory: ProcessMemory?
        var reads: Int?
        var decodes: Int?
        let coordinator = try XCTUnwrap(session.coordinator)
        let history = await editing.document.history()
        let revision = await editing.document.revision
        for index in 0..<65 {
            for enabled in index % 2 == 0 ? [false, true] : [true, false] {
                let expected = index % 2 == 0 ? "20 hearts · 40 HP" : "3 hearts · 6 HP"
                let started = ProcessInfo.processInfo.systemUptime
                if enabled {
                    editing.select(selected[index % 2])
                    await editing.waitForSelection()
                } else {
                    editing.clear()
                }
                host.rootView = AnyView(
                    MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false)
                        .frame(width: 640, height: 640).hoverHints())
                var ready = false
                for _ in 0..<200 {
                    host.layoutSubtreeIfNeeded()
                    let health = targets(host).first { $0.accessibilityHelp()?.hasPrefix("Health\n") == true }?.accessibilityHelp()
                    ready = enabled ? health?.contains(expected) == true : health == nil
                    if ready { break }
                    try await Task.sleep(for: .milliseconds(5))
                }
                guard ready else { throw WorldError.invalid("Prepared map status did not reach the selected saved health") }
                host.displayIfNeeded()
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
                if index >= 5 { if enabled { status.append(elapsed) } else { baseline.append(elapsed) } }
            }
            if index == 4 {
                await session.maps.waitUntilIdle()
                for _ in 0..<100 {
                    if await coordinator.statistics().active == 0 { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                let prepared = await coordinator.statistics()
                XCTAssertEqual(prepared.active, 0)
                memory = ProcessMemory.read()
                reads = prepared.readCount
                decodes = prepared.products.decodes
            }
        }
        let after = ProcessMemory.read()
        let counters = await coordinator.statistics()
        XCTAssertEqual(counters.readCount, reads)
        XCTAssertEqual(counters.products.decodes, decodes)
        XCTAssertEqual(baseline.count, 60)
        XCTAssertEqual(status.count, 60)
        let afterHistory = await editing.document.history()
        let afterRevision = await editing.document.revision
        XCTAssertEqual(afterHistory.cursor, history.cursor)
        XCTAssertEqual(afterRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        let report: [String: Any] = [
            "background_markers": 20000, "viewport": "640x640 offscreen,1x", "pairs": 60,
            "without_status_ms": baseline, "status_ready_and_frame_ms": status, "memory_after_warmup": memory?.fields ?? [:],
            "memory_after_60_pairs": after?.fields ?? [:], "reads_after_warmup": reads ?? -1, "reads_after": counters.readCount,
            "decodes_after_warmup": decodes ?? -1, "decodes_after": counters.products.decodes,
            "scope":
                "Select or clear a prepared saved entity to matching health and cached map frame, including selection information; initial Open and physical window/GPU presentation excluded.",
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("entity-status-dense-render.json"))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("entity-status-dense-render.png"))
        await session.shutdown()
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}
