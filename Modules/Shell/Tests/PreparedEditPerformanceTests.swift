import Assets
import Document
import Editing
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PreparedEditPerformanceTests: XCTestCase {
    func testExactPreviewAndApply() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for (name, size) in [("section", SIMD3(16, 16, 16)), ("tall", SIMD3(16, 256, 16))] {
            let fixture = try ScenarioFixture(size: size)
            defer { fixture.remove() }
            let original = try Data(contentsOf: fixture.file)
            let document = try await fixture.document()
            let sink = PreparedEditPreviewSink()
            let editing = EditingSession(
                document: document,
                showPreview: { geometry in
                    await sink.install(geometry)
                    return nil
                }
            ) { _ in }
            let materials = MaterialLibrary(
                textures: ["stone", "dirt"].map { TexturePixels(name: $0, rgba: Array(repeating: 255, count: 1024)) },
                layers: ["stone": 0, "dirt": 1])
            editing.exportMaterials = materials
            let selection = fixture.value.selection(at: .zero)
            let proposal = EditProposal.edit(RegionEdit(selection: selection, state: BlockState(name: "minecraft:dirt", properties: [:])))
            let input = fixture.data + materials.fingerprint + Data("preview-apply-v1: exact full fill; one Undo; source unchanged".utf8)
            let prepare = {
                editing.replacePreview(proposal, accepting: editing.previewDataInput)
                await editing.previewWork.wait()
            }
            let apply = {
                let geometry = await sink.geometry
                editing.apply()
                await editing.waitForAction()
                return geometry
            }
            let verify = { (geometry: PreviewGeometry?) async throws in
                XCTAssertEqual(geometry?.changedCells, selection.volume, editing.previewDetail)
                XCTAssertEqual(geometry?.replacedBlocks.count, selection.volume)
                let area = Double(2 * (size.x * size.y + size.x * size.z + size.y * size.z))
                XCTAssertEqual(ScenarioFixture.surfaceArea(try XCTUnwrap(geometry).vertices), area, accuracy: 0.01)
                let value = try await document.readSelection(selection)
                for index in value.indices { XCTAssertEqual(value.palette[Int(index)].name, "minecraft:dirt") }
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertEqual(history.cursor, 1)
                XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            }
            let cleanup = {
                editing.undo()
                await editing.waitForAction()
                await editing.previewWork.wait()
                let value = try await document.readSelection(selection)
                for index in value.indices { XCTAssertEqual(value.palette[Int(index)].name, "minecraft:stone") }
            }
            try await benchmark.measure(
                "preview-apply-" + name, fixture: input, units: selection.volume,
                cache: "warm-document", budget: 30_000, viewport: "none-cpu-publication",
                operation: {
                    await prepare()
                    return await apply()
                }, verify: verify, cleanup: cleanup)
            try await benchmark.measure(
                "ready-preview-apply-" + name, fixture: input, units: selection.volume,
                cache: "warm-document-ready-preview", budget: 30_000, viewport: "none-cpu-publication",
                prepare: prepare, operation: apply, verify: verify, cleanup: cleanup)
            await editing.finish()
        }
    }
}

private actor PreparedEditPreviewSink {
    private(set) var geometry: PreviewGeometry?
    func install(_ geometry: PreviewGeometry?) { self.geometry = geometry }
}
