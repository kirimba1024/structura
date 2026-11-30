import AppKit
import Assets
import Document
import Editing
import Formats
import Meshing
import PixelUI
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class QuarantineWorkflowTests: XCTestCase {
    func testIssuesInspectNonFiniteTypedNBTAndCancelKeepsTheOriginal() async throws {
        let fixture = try QuarantineWorkflowFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let editing = EditingSession(document: document) { _ in }
        let review = QuarantineReview(worker: editing.files)
        await review.load(document: document, center: SaveWorldFixture.first)
        XCTAssertEqual(review.query?.total, 1)
        XCTAssertEqual(review.query?.columns, 9)
        let entry = try XCTUnwrap(review.chosen)
        XCTAssertNil(entry.record.position)
        XCTAssertTrue(review.inspecting)
        await review.inspect()
        XCTAssertFalse(review.inspecting)
        XCTAssertTrue(review.rows.contains { $0.path == [.key("Pos"), .index(0)] && $0.tag == 6 && $0.summary.contains("nan") })
        let bytes = try await review.rawBase64(for: entry.record)
        XCTAssertEqual(Data(base64Encoded: bytes), entry.record.payload)
        XCTAssertFalse(review.raw.isEmpty)
        editing.acceptProposal(.quarantineRemoval(entry))
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.presentedPreview?.edit, editing.previewDetail)
        XCTAssertEqual(editing.overlay?.showsBounds, false)
        XCTAssertTrue(editing.previewDetail.contains("including all of its passengers"))
        let before = await document.status()
        XCTAssertFalse(before.isDirty)
        XCTAssertFalse(before.canUndo)
        editing.cancel()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        try fixture.verifyOriginal()
        await editing.finish()
    }

    func testApplyAcceptsOnlyTheShownRemovalThenSaveAndUndoRestoreItsExactBytes() async throws {
        let fixture = try QuarantineWorkflowFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let query = try await document.quarantined(around: SaveWorldFixture.first)
        let entry = try XCTUnwrap(query.entries.first)
        let editing = EditingSession(document: document) { _ in }
        editing.acceptProposal(.quarantineRemoval(entry))
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit)
        editing.apply()
        await editing.waitForAction()
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.commandID, prepared.command.identifier)
        await expectSelectiveUndoRestriction(.quarantine, in: editing)
        let current = try await document.quarantined(around: SaveWorldFixture.first)
        XCTAssertEqual(current.total, 0)
        try fixture.verifyOriginal()
        _ = try await document.save()
        let saved = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        XCTAssertTrue(saved.column.quarantined?.isEmpty != false)
        XCTAssertEqual(saved.column.entities.count, 2)
        editing.undo()
        await editing.waitForAction()
        _ = try await document.save()
        let restored = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        XCTAssertEqual(restored.column.quarantined?.first?.payload, entry.record.payload)
        await editing.finish()
    }

    func testAChangedDocumentCannotReprepareADifferentDestructiveRemovalAtApply() async throws {
        let fixture = try QuarantineWorkflowFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let query = try await document.quarantined(around: SaveWorldFixture.first)
        let entry = try XCTUnwrap(query.entries.first)
        let editing = EditingSession(document: document) { _ in }
        editing.acceptProposal(.quarantineRemoval(entry))
        await editing.previewWork.wait()
        _ = try await document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        editing.apply()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.message.contains("no longer current"), editing.statusModel.message)
        let history = await document.history()
        let current = try await document.quarantined(around: SaveWorldFixture.first)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(current.total, 1)
        try fixture.verifyOriginal()
        await editing.finish()
    }

    func testCachedTerrainCarriesTheSameVisibleIssueWithDiagnosticsOff() async throws {
        let fixture = try QuarantineWorkflowFixture()
        defer { fixture.remove() }
        let cache = fixture.base.world.appendingPathComponent("cache")
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        let cold = TerrainProducts(world: fixture.base.world, materials: materials, cache: TerrainCache(directory: cache))
        let first = try await cold.prepare(SaveWorldFixture.first)
        await cold.finish()
        XCTAssertTrue(first?.packet.opaque.isEmpty == false)
        let notices = try XCTUnwrap(first?.packet.issues)
        let quarantined = notices.filter { $0.contains("saved records are quarantined") }
        XCTAssertEqual(quarantined.count, 1, notices.sorted().description)
        XCTAssertEqual(notices.subtracting(quarantined), [TerrainPacket.missingSavedLightIssue, TerrainPacket.unverifiedLightingIssue])
        print("Quarantine terrain issues: \(notices.sorted())")
        let warm = TerrainProducts(world: fixture.base.world, materials: materials, cache: TerrainCache(directory: cache))
        let reused = try await warm.prepare(SaveWorldFixture.first)
        await warm.finish()
        XCTAssertTrue(reused?.reused == true)
        XCTAssertEqual(reused?.packet.issues, first?.packet.issues)
        let options = try LaunchOptions(["--diagnostics", "off", "--no-cache"])
        let log = IssueLog(directory: nil, mode: .off)
        let session = DocumentSession(options: options, issues: log)
        let stats = await warm.statistics()
        let update = StreamingStatus(
            loaded: 1, requested: 1, missing: 0, active: 0, readCount: 0, reuseCount: 1,
            meshMilliseconds: 0, cpuBytes: 0, approximateStates: [], products: stats, completeRadiusMilliseconds: nil, errors: [],
            issues: reused?.packet.issues.sorted() ?? [])
        session.show(update)
        session.show(update)
        let visible = notices.subtracting([TerrainPacket.missingSavedLightIssue])
        XCTAssertEqual(log.issues.count, visible.count)
        for notice in visible { XCTAssertTrue(log.details.contains(notice)) }
        XCTAssertEqual(log.occurrenceCount, 0)
        XCTAssertTrue(log.details.contains("quarantined"))
        XCTAssertFalse(log.details.contains("Saved light"))
        XCTAssertTrue(reused?.packet.missingSavedLight == true)
        await session.shutdown()
    }

    func testIssuesBoundTheListWhileReportingTheCompleteRecordCount() async throws {
        let fixture = try QuarantineWorkflowFixture(count: 300)
        defer { fixture.remove() }
        let document = fixture.document()
        let query = try await document.quarantined(around: SaveWorldFixture.first)
        XCTAssertEqual(query.total, 300)
        XCTAssertEqual(query.entries.count, 256)
        XCTAssertEqual(Set(query.entries.map(\.id)).count, 256)
        let next = try await document.quarantined(around: SaveWorldFixture.first, offset: query.entries.count)
        XCTAssertEqual(next.total, 300)
        XCTAssertEqual(next.entries.count, 44)
        XCTAssertTrue(Set(query.entries.map(\.id)).isDisjoint(with: next.entries.map(\.id)))
        try fixture.verifyOriginal()
    }

    func testIssuesUsesItsCountedPageWhenSwitchingTabsThenReadsTheNextPage() async throws {
        let fixture = try QuarantineWorkflowFixture(count: 300)
        defer { fixture.remove() }
        let reads = QuarantineColumnReads()
        let backing = fixture.backing
        let document = WorldDocument(world: fixture.base.world, persistence: backing) { address in
            await reads.record()
            if address == .init(x: -1, z: -1) { throw WorldError.invalid("Unreadable neighbour") }
            return try backing.source(address)
        }
        let editing = EditingSession(document: document) { _ in }
        let log = IssueLog(directory: nil, mode: .off)
        let tab = IssuesSheet.RecordsTab(editing: editing, center: SaveWorldFixture.first)
        let frame = NSRect(x: 0, y: 0, width: 760, height: 520)
        let host = NSHostingView(rootView: IssuesSheet(log: log, records: tab))
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        host.frame = frame
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }

        func hint(_ prefix: String, in view: NSView) -> HoverHintTarget? {
            if let target = view as? HoverHintTarget, target.accessibilityHelp()?.hasPrefix(prefix) == true, !target.isHiddenOrHasHiddenAncestor {
                return target
            }
            return view.subviews.lazy.compactMap { hint(prefix, in: $0) }.first
        }

        let records = "Unreadable records · at least 300"
        await waitForLayout(host, when: { hint("Recent issues\n", in: host) != nil })
        let initial = await reads.count
        XCTAssertEqual(initial, 9)
        XCTAssertTrue(log.details.contains("Unreadable neighbour"))
        tab.shown = true
        await waitForLayout(host, when: { hint("\(records)\n", in: host) != nil && hint("Next records\n", in: host) != nil })
        let afterSwitch = await reads.count
        XCTAssertEqual(afterSwitch, 9)
        XCTAssertTrue(tab.review.canGoForward)
        tab.review.nextPage()
        await waitForLayout(host, when: { tab.review.offset == 256 && !tab.review.loading && hint("Previous records\n", in: host) != nil })
        XCTAssertEqual(tab.review.chosen?.record.index, 257)
        let afterNext = await reads.count
        XCTAssertEqual(afterNext, 18)
        tab.shown = false
        await waitForLayout(host, when: { hint("Recent issues\n", in: host) != nil })
        tab.shown = true
        await waitForLayout(host, when: { hint("\(records)\n", in: host) != nil && hint("Previous records\n", in: host) != nil })
        XCTAssertEqual(tab.review.offset, 256)
        let afterReturn = await reads.count
        XCTAssertEqual(afterReturn, 18)
        try fixture.verifyOriginal()
        await editing.finish()
    }

    func testPreparedRawCopyUsesTheCapturedRecordAndPreservesNewerClipboardText() async throws {
        let log = IssueLog(directory: nil, mode: .off)
        let fixture = try QuarantineWorkflowFixture(count: 2)
        defer { fixture.remove() }
        let document = fixture.document()
        let editing = EditingSession(document: document) { _ in }
        let review = QuarantineReview(worker: editing.files)
        await review.load(document: document, center: SaveWorldFixture.first)
        let entries = try XCTUnwrap(review.query?.entries)
        let first = try XCTUnwrap(entries.first)
        let other = try XCTUnwrap(entries.last?.record)
        let second = QuarantineEntry(
            record: QuarantinedRecord(
                column: other.column, folder: other.folder, path: other.path, index: other.index, payload: other.payload + Data([0xff]),
                reason: other.reason, position: other.position, dataVersion: other.dataVersion), selection: first.selection, sourceDigest: first.sourceDigest)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        for copyDetails in [false, true] {
            let (held, release) = AsyncStream<Void>.makeStream()
            defer { release.finish() }
            let preparing = expectation(description: "Raw NBT copy waiting for preparation")
            IssueLog.copy("Previous clipboard text", to: pasteboard)
            review.chosen = first
            let record = try XCTUnwrap(review.chosen?.record)
            let copy = log.copyPrepared(
                to: pasteboard,
                prepare: {
                    preparing.fulfill()
                    for await _ in held {}
                    return try await review.rawBase64(for: record)
                })
            await fulfillment(of: [preparing], timeout: 5)
            review.chosen = second
            let details = review.recordDetails
            if copyDetails { IssueLog.copy(details, to: pasteboard) }
            release.finish()
            await copy.value
            let content = try XCTUnwrap(pasteboard.string(forType: .string))
            if copyDetails {
                XCTAssertEqual(content, details)
                XCTAssertTrue(content.contains(second.id))
            } else {
                XCTAssertEqual(Data(base64Encoded: content), first.record.payload)
            }
        }
        let previous = pasteboard.string(forType: .string)
        let failed = log.copyPrepared(to: pasteboard, prepare: { throw WorldError.invalid("Could not prepare raw NBT") })
        await failed.value
        XCTAssertEqual(pasteboard.string(forType: .string), previous)
        XCTAssertTrue(log.details.contains("Could not prepare raw NBT"))
        await editing.finish()
    }
}

private actor QuarantineColumnReads {
    private(set) var count = 0
    func record() { count += 1 }
}

final class QuarantineWorkflowFixture: Sendable {
    let base: SaveWorldFixture
    let backing: DocumentPersistence
    let original: Data

    init(count: Int = 1) throws {
        base = try SaveWorldFixture()
        backing = .world(base.world)
        var fields = try SaveWorldFixture.fields(base.root(folder: "entities"))
        let bad: NBT = .compound([
            "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(Double(bitPattern: 0x7ff8_0000_0000_0123)), .double(2), .double(3)]),
            "foreign:typed": SaveWorldFixture.typed,
        ])
        fields["Entities"] = .list(type: 10, [base.parent] + Array(repeating: bad, count: count))
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: base.world.appendingPathComponent("entities"))
        original = try Data(contentsOf: base.world.appendingPathComponent("entities/r.0.0.mca"))
    }

    func document() -> WorldDocument {
        let backing = backing
        return WorldDocument(world: base.world, persistence: backing) { try backing.source($0) }
    }

    func verifyOriginal() throws { XCTAssertEqual(try Data(contentsOf: base.world.appendingPathComponent("entities/r.0.0.mca")), original) }
    func remove() { base.remove() }
}
