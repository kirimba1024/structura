import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class DurabilityPerformanceTests: XCTestCase {
    func testUndoRedoAndStatusAcrossSectionAndTallColumn() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        for height in [16, 256] {
            let fixture = try ScenarioFixture(size: SIMD3(16, height, 16))
            defer { fixture.remove() }
            let document = try await fixture.document()
            let selection = fixture.value.selection(at: .zero)
            let glass = BlockState(name: "minecraft:glass", properties: [:])
            _ = try await document.fill(selection, with: glass, id: UUID())
            for undo in [true, false] {
                try await benchmark.measure(
                    "\(undo ? "undo" : "redo")-\(selection.volume)", fixture: fixture.data, units: selection.volume,
                    budget: 2000, viewport: "Document CPU ready; no meshing or present",
                    operation: {
                        let change = try await undo ? document.undo(id: UUID()) : document.redo(id: UUID())
                        return (change, await document.status())
                    },
                    verify: { change, status in
                        XCTAssertEqual(change.changedBlocks, selection.volume)
                        XCTAssertEqual(status.canRedo, undo)
                        let value = try await document.readSelection(selection)
                        let expected = undo ? fixture.value.palette[0] : glass
                        XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)] == expected })
                    },
                    cleanup: {
                        if undo { _ = try await document.redo(id: UUID()) } else { _ = try await document.undo(id: UUID()) }
                    })
                if undo { _ = try await document.undo(id: UUID()) }
            }
        }
    }

    func testFourFileDurableSaveWithTypedEntitiesPOIAndProtectedProfile() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        var fixture: SaveWorldFixture?
        var document: WorldDocument?
        try await benchmark.measure(
            "save-four-files", fixture: try NBTWriter.encode(SaveWorldFixture.typed) + Data("Anvil3955, two regions, POI, pig/chicken, untouched profile".utf8),
            units: 4, cache: "fresh-world-and-document", budget: 5000, viewport: "Full durable Save; no GPU",
            prepare: {
                let value = try SaveWorldFixture()
                fixture = value
                document = value.document()
                try await value.edit(XCTUnwrap(document))
            }, operation: { try await XCTUnwrap(document).save() },
            verify: { _ in
                let value = try XCTUnwrap(fixture)
                let document = try XCTUnwrap(document)
                let reader = AnvilReader(world: value.world)
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
                XCTAssertTrue(status.canUndo)
                XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
                XCTAssertEqual(try reader.read(SaveWorldFixture.second)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
                XCTAssertEqual(try value.root(folder: "poi")["Sections"]?["0"]?["Valid"], .byte(0))
                XCTAssertEqual(try value.root(folder: "entities")["Entities"]?.items.first?["test:entity"], SaveWorldFixture.typed)
                XCTAssertEqual(try Data(contentsOf: value.profile), value.profileBytes)
                XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))), value.neighborPayload)
            },
            cleanup: {
                fixture?.remove()
                fixture = nil
                document = nil
            }, counters: { ["files_written": 4, "changed_columns": 2] })
    }
}
