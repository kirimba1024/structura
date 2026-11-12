import Assets
import Concurrency
import Document
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Shell

@MainActor final class EditingPerformanceTests: XCTestCase {
    func testSingleBlockEditUndoRedoAtSectionBoundaries() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = try ScenarioFixture(size: SIMD3(32, 32, 32))
        defer { fixture.remove() }
        let document = try await fixture.document()
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        for (name, point) in [
            ("center", BlockPosition(x: 8, y: 8, z: 8)), ("face", BlockPosition(x: 15, y: 15, z: 8)), ("corner", BlockPosition(x: 15, y: 15, z: 15)),
        ] {
            let selection = BlockSelection(point, point)
            try await benchmark.measure(
                "edit-single-" + name, fixture: fixture.data + Data(name.utf8), units: 1, budget: 1000, viewport: "none-cpu-publication",
                operation: {
                    let fill = try await document.fill(selection, with: glass, id: UUID())
                    _ = try await document.undo(id: UUID())
                    let redo = try await document.redo(id: UUID())
                    return (fill, redo)
                },
                verify: { result in
                    XCTAssertEqual(result.0.changedBlocks, 1)
                    XCTAssertEqual(result.1.changedBlocks, 1)
                    let value = try await document.readSelection(fixture.value.selection(at: .zero))
                    for y in 0..<32 {
                        for z in 0..<32 {
                            for x in 0..<32 {
                                let p = BlockPosition(x: x, y: y, z: z)
                                XCTAssertEqual(value.state(p), p == point ? glass : fixture.value.palette[0])
                            }
                        }
                    }
                },
                cleanup: {
                    _ = try await document.undo(id: UUID())
                    let restored = try await document.readSelection(selection)
                    XCTAssertEqual(restored.state(.zero), fixture.value.palette[0])
                })
        }
    }

    func testPreparationAndDigestStagesUseTheSameExactPages() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let address = ColumnAddress(x: 0, z: 0)
        let source = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
        let selection = BlockSelection(.zero, BlockPosition(x: 15, y: 15, z: 15))
        let edits = [RegionEdit(selection: selection, state: glass)]
        let placements: [[NBT]] = [[]]
        let inputs = try EditPreparation.Inputs(edits: edits, placements: placements)
        let worker = WorkPool(name: "Measured edit stages", count: 1)
        let fixture = Data("Anvil3955 section0 stone4096 -> glass4096; exact-pages-v1".utf8)
        try await benchmark.measure(
            "edit-prepare-4096", fixture: fixture, units: 4096, budget: 1000, viewport: "none-cpu-publication",
            operation: {
                try await worker.runCancellable { check in
                    try EditPreparation.column(source, view: DocumentView(), edits: edits, placements: placements, inputs: inputs, check: check)
                }
            },
            verify: { prepared in
                XCTAssertEqual(prepared.count, 4096)
                XCTAssertEqual(prepared.pages.count, 1)
                let page = try XCTUnwrap(prepared.pages.first?.after.page)
                for index in 0..<4096 { XCTAssertEqual(page.palette[Int(page.indices[index])], glass) }
                XCTAssertNil(prepared.entities)
            })
        let prepared = try EditPreparation.column(source, view: DocumentView(), edits: edits, placements: placements, inputs: inputs)
        try await benchmark.measure(
            "edit-digest-4096", fixture: fixture, units: 4096, budget: 1000, viewport: "none-cpu-publication",
            operation: {
                try await worker.run {
                    var view = DocumentView()
                    try view.apply(prepared.pages, forward: true)
                    return view
                }
            },
            verify: { view in
                XCTAssertEqual(view.pages[address]?[0]?.page, prepared.pages[0].after.page)
                XCTAssertNotNil(view.digests[address])
                XCTAssertNotNil(view.pageDigests[address]?[0])
            })
    }

    func testGrowingStrokePublishesExactPreviewThenAppliesOneUndo() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let fixture = try ScenarioFixture(size: SIMD3(40, 1, 50))
        defer { fixture.remove() }
        let originalFile = try Data(contentsOf: fixture.file)
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024)),
                TexturePixels(name: "glass", rgba: [UInt8](repeating: 128, count: 1024)),
            ], layers: ["stone": 0, "glass": 1])
        let document = try await fixture.document()
        let sink = StrokePreviewSink()
        let editing = EditingSession(document: document, showPreview: { geometry in await sink.install(geometry) }) { _ in }
        editing.exportMaterials = materials
        editing.brushModel.pointerTool = .paint
        editing.brushModel.brushRadius = 0
        editing.brushModel.applyImmediately = false
        editing.materialModel.blockIdentifier = "minecraft:glass"
        var times: [Double] = []
        try await benchmark.measure(
            "edit-stroke-2000",
            fixture: fixture.data + materials.fingerprint + Data("50 rows of 40 cells; 100 ordered samples; exact preview each; apply-v1".utf8),
            units: 2000, cache: "warm-document-exact-preview-each-sample", budget: 30_000, viewport: "none-cpu-publication",
            operation: {
                times = []
                for z in 0..<50 {
                    for x in z % 2 == 0 ? [0, 39] : [39, 0] {
                        let ray = BlockRay(origin: SIMD3(Double(x) + 0.5, 20, Double(z) + 0.5), direction: SIMD3(0, -1, 0))
                        let started = ProcessInfo.processInfo.systemUptime
                        if times.isEmpty { editing.beginStroke(ray) } else { editing.sampleStroke(ray) }
                        await editing.waitForStroke()
                        await editing.previewWork.wait()
                        times.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
                    }
                }
                editing.releaseStroke()
                await editing.waitForStroke()
                await editing.previewWork.wait()
                let geometry = sink.geometry
                editing.apply()
                await editing.waitForAction()
                return geometry
            },
            verify: { geometry in
                XCTAssertEqual(times.count, 100)
                XCTAssertEqual(geometry?.changedCells, 2000)
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertEqual(history.cursor, 1)
                let value = try await document.readSelection(fixture.value.selection(at: .zero))
                for z in 0..<50 {
                    for x in 0..<40 {
                        XCTAssertEqual(value.state(BlockPosition(x: x, y: 0, z: z))?.name, "minecraft:glass")
                    }
                }
                XCTAssertEqual(try Data(contentsOf: fixture.file), originalFile)
            },
            cleanup: {
                editing.undo()
                await editing.waitForAction()
                await editing.previewWork.wait()
                let value = try await document.readSelection(fixture.value.selection(at: .zero))
                for z in 0..<50 {
                    for x in 0..<40 {
                        XCTAssertEqual(value.state(BlockPosition(x: x, y: 0, z: z))?.name, "minecraft:stone")
                    }
                }
                let history = await document.history()
                XCTAssertEqual(history.cursor, 0)
            },
            counters: {
                [
                    "samples": 100, "first_10_microseconds": Int(times.prefix(10).reduce(0, +) * 1000),
                    "last_10_microseconds": Int(times.suffix(10).reduce(0, +) * 1000),
                ]
            })
        await editing.finish()
    }

    func testSingleSectionDigestWithRetainedPatches() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let address = ColumnAddress(x: 0, z: 0)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        for count in [1, 16, 64] {
            let patches = (0..<count).map { y in
                PageChange(
                    address: PageAddress(column: address, y: y), before: nil,
                    after: PagePatch(page: SectionPage(y: y, palette: [stone], indices: [UInt16](repeating: 0, count: 4096)), removedObjects: []))
            }
            var initial = DocumentView()
            try initial.apply(patches, forward: true)
            let y = count - 1
            let edit = PageChange(
                address: PageAddress(column: address, y: y), before: patches[y].after,
                after: PagePatch(page: SectionPage(y: y, palette: [glass], indices: [UInt16](repeating: 0, count: 4096)), removedObjects: []))
            let fixture = Data("document-digest-v1: \(count) retained stone sections; last section glass; 16 apply/undo pairs".utf8)
            try await benchmark.measure(
                "edit-digest-retained-\(count)", fixture: fixture, units: 32, budget: 10_000, viewport: "none-cpu-publication",
                operation: {
                    var view = initial
                    for _ in 0..<16 {
                        try view.apply([edit], forward: true)
                        try view.apply([edit], forward: false)
                    }
                    return view
                },
                verify: { view in
                    XCTAssertEqual(view.stateDigest, initial.stateDigest)
                    XCTAssertEqual(view.pages[address]?.count, count)
                    XCTAssertEqual(view.pages[address]?[y]?.page.palette, [stone])
                })
        }
    }

    func testWholeSectionFillAndReplace() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let palette = (0..<8).map { BlockState(name: "example:block_\($0)", properties: [:]) }
        let indices = (0..<4096).map { UInt16($0 % 8) }
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let worker = WorkPool(name: "Measured palette replacement", count: 1)
        for count in [1, 16, 64] {
            let pages = Dictionary(uniqueKeysWithValues: (0..<count).map { ($0, SectionPage(y: $0, palette: palette, indices: indices)) })
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: pages, sourceBytes: 0, fingerprint: 0)
            let bounds = BlockSelection(.zero, BlockPosition(x: 15, y: count * 16 - 1, z: 15))
            for replace in [false, true] {
                let name = "palette-\(replace ? "replace" : "fill")-\(count)"
                let edit = RegionEdit(selection: bounds, state: glass, matching: replace ? palette[2] : nil)
                let fixture = Data("palette-replacement-v1: \(name); eight example:block_i states; indices=i%8; replace state 2 or fill all".utf8)
                try await benchmark.measure(
                    name, fixture: fixture, units: bounds.volume, budget: 10_000, viewport: "none-cpu-publication",
                    operation: { try await worker.runCancellable { check in try BlockFill.changes(in: column, edit: edit, check: check) } },
                    verify: { changes in
                        XCTAssertEqual(changes.count, count)
                        XCTAssertEqual(changes.reduce(0) { $0 + $1.changedCells.count }, bounds.volume / (replace ? 8 : 1))
                        for change in changes {
                            for i in 0..<4096 {
                                let expected = !replace || i % 8 == 2
                                XCTAssertEqual(change.changedCells.contains(i), expected)
                                XCTAssertEqual(change.page.palette[Int(change.page.indices[i])], expected ? glass : palette[i % 8])
                            }
                        }
                    })
            }
        }
    }

    func testPalettePredicatesKeepExactCellsAcrossSectionSizes() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let address = ColumnAddress(x: -1, z: 2)
        let palette = (0..<8).map { BlockState(name: "example:block_\($0)", properties: ["axis": $0 % 2 == 0 ? "x" : "y", "mark": "keep"]) }
        let indices = (0..<4096).map { UInt16($0 % 8) }
        let pages = Dictionary(uniqueKeysWithValues: (0..<16).map { ($0, SectionPage(y: $0, palette: palette, indices: indices)) })
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: pages, sourceBytes: 0, fingerprint: 0)
        let selection = BlockSelection(BlockPosition(x: -16, y: 0, z: 32), BlockPosition(x: -1, y: 255, z: 47))
        let point = BlockPosition(x: -15, y: 1, z: 33)
        let stateRule = BlockPredicate.all([
            .solid, .property("axis", "x"), .not(.property("mark", "skip")),
            .oneOf((0..<24).map { .name("example:absent_\($0)") } + [.name("example:block_2"), .name("example:block_4")]),
        ])
        let cases: [(String, BlockPredicate, BlockSelection, Int)] = [
            ("single", .any, BlockSelection(point, point), 1),
            ("simple", .any, selection, 65_536),
            ("state", stateRule, selection, 16_384),
            ("mixed", .all([stateRule, .height(16...239)]), selection, 14_336),
        ]
        let worker = WorkPool(name: "Measured palette conditions", count: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        for (name, predicate, bounds, count) in cases {
            let edit = RegionEdit(selection: bounds, state: glass, predicate: predicate)
            let fixture = Data(
                "palette-condition-v1 \(name): 16 sections; eight example:block_i states; indices=i%8; x on even states; accept 2/4; 24 absent names".utf8)
            try await benchmark.measure(
                "edit-predicate-" + name, fixture: fixture, units: bounds.volume, budget: 10_000, viewport: "none-cpu-publication",
                operation: { try await worker.runCancellable { check in try BlockFill.changes(in: column, edit: edit, check: check) } },
                verify: { changes in
                    XCTAssertEqual(changes.reduce(0) { $0 + $1.changedCells.count }, count)
                    for change in changes {
                        XCTAssertTrue(change.removedObjects.isEmpty)
                        XCTAssertTrue(change.addedObjects.isEmpty)
                        for i in 0..<4096 {
                            let y = change.page.y * 16 + i / 256
                            let expected =
                                name == "single"
                                ? change.page.y == 0 && i == 273
                                : name == "simple" || ((i % 8 == 2 || i % 8 == 4) && (name != "mixed" || (16...239).contains(y)))
                            XCTAssertEqual(change.changedCells.contains(i), expected)
                            XCTAssertEqual(change.page.palette[Int(change.page.indices[i])], expected ? glass : palette[i % 8])
                        }
                    }
                })
        }
    }
}

@MainActor private final class StrokePreviewSink {
    var geometry: PreviewGeometry?
    func install(_ geometry: PreviewGeometry?) -> PreparedPreview? {
        self.geometry = geometry
        return nil
    }
}
