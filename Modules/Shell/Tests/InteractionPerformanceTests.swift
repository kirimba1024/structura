import CoreGraphics
import Inspection
import MapsCore
import Meshing
import XCTest

@testable import Shell

@MainActor final class InteractionPerformanceTests: XCTestCase {
    func testPickingExactTargetsAcrossBatchSizes() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let scenario = try await InteractionWorkflowScenario(mode: benchmark.mode)
        do {
            for count in [32, 64, 128] {
                try await benchmark.measure(
                    "picking-\(count)", fixture: scenario.data, units: count, budget: 1000, viewport: "none-cpu-publication",
                    prepare: { await scenario.settle() }, operation: { await scenario.pick(count: count) },
                    verify: { try await scenario.verifyPicks($0, count: count) }, cleanup: { await scenario.settle() })
            }
        } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    func testCursorPreviewAcrossOneHundredEqualBlocks() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = CursorPreviewFixture()
        let preview = CursorPreview()
        let data = Data("cursor-preview-v1: 100 stone blocks, x=0..<100 y1 z1, 128px, synthetic red stone and green dirt".utf8)
        try await benchmark.measure(
            "cursor-preview-100", fixture: data, units: 100, cache: "fresh-preview-warm-memory-source", budget: 10_000,
            viewport: "none-cpu-publication", prepare: { preview.reset() },
            operation: {
                var images: [CGImage] = []
                for x in 0..<100 { images.append(try await fixture.show(x, in: preview)) }
                return images
            },
            verify: { images in
                XCTAssertEqual(images.count, 100)
                let first = try XCTUnwrap(images.first)
                let pixels = try XCTUnwrap(first.dataProvider?.data) as Data
                XCTAssertGreaterThan(stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] != 0 }.count, 100)
                for image in images {
                    XCTAssertEqual(image.width, 128)
                    XCTAssertEqual(image.height, 128)
                    XCTAssertEqual(try XCTUnwrap(image.dataProvider?.data) as Data, pixels)
                }
            }, cleanup: { preview.reset() })
    }

    func testEntityDragPreviewCancelApplyAndImmediatePreserveTheDocument() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let scenario = try await InteractionWorkflowScenario(mode: benchmark.mode)
        do {
            for action in InteractionWorkflowScenario.DragAction.allCases {
                try await benchmark.measure(
                    "entity-drag-" + action.rawValue, fixture: scenario.data + Data(action.rawValue.utf8), units: 65,
                    cache: "warm-session-through-action-completion", budget: 1000, viewport: "none-cpu-publication",
                    prepare: { await scenario.settle() }, operation: { try await scenario.drag(action) },
                    verify: { try await scenario.verifyDrag($0, action: action) }, cleanup: { try await scenario.resetDrag(action) })
            }
        } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    func testSixSidesPublicationAndCachedSwitchingAcrossScales() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for height in [16, 32, 64] {
            let scenario = try await PreviewWorkflowScenario(height: height)
            defer { scenario.finish() }
            try await benchmark.measure(
                "preview-sides-\(scenario.value.indices.count)", fixture: scenario.data, units: scenario.value.indices.count,
                cache: "fresh-preview-ready-input", budget: 1000, viewport: "none-cpu-publication", operation: { try await scenario.build() },
                verify: { scenario.verify($0) })
            let expected = try await scenario.build()
            _ = try await scenario.switchViews()
            try await benchmark.measure(
                "preview-switch-\(scenario.value.indices.count)", fixture: scenario.data, units: 16, budget: 1000, viewport: "none-cpu-publication",
                operation: { try await scenario.switchViews() },
                verify: { sheets in
                    XCTAssertEqual(sheets.count, 16)
                    for sheet in sheets {
                        XCTAssertEqual(sheet.views.map(\.pixels), expected.views.map(\.pixels))
                        XCTAssertEqual(sheet.views.map(\.depths), expected.views.map(\.depths))
                    }
                })
        }
    }

    func testEntitySixSidesNormalizeBothRotationsAndPublishRealTextures() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let scenario = try await EntityPreviewScenario(mode: benchmark.mode)
        do {
            try await benchmark.measure(
                "preview-entity-sides", fixture: scenario.data, units: 2, cache: "fresh-preview-ready-input", budget: 1000, viewport: "none-cpu-publication",
                operation: { try await scenario.build() }, verify: { try await scenario.verify($0) })
        } catch {
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }
}
