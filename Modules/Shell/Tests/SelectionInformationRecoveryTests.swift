import AppKit
import Document
import Editing
import Foundation
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionInformationRecoveryTests: XCTestCase {
    private let first = BlockPosition(x: 0, y: 0, z: 0)
    private let second = BlockPosition(x: 16, y: 0, z: 0)

    func testChangingBlockImmediatelyClearsThePreviousNameAndNBT() async throws {
        let model = EditingSelectionModel()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-names")) { address in
            Self.source(address)
        }
        model.selected = .init(a: first, b: first)
        model.updateInformation(document: document, shapes: nil)
        await model.information.wait()
        XCTAssertEqual(model.selectionState?.name, "minecraft:chest")
        XCTAssertEqual(model.selectionObject?["Marker"], .long(9_007_199_254_740_993))
        model.selected = .init(a: second, b: second)
        model.updateInformation(document: document, shapes: nil)
        XCTAssertNil(model.selectionState)
        XCTAssertNil(model.selectionObject)
        XCTAssertNil(model.informationFailure)
        XCTAssertFalse(model.informationUnavailable)
        await model.information.wait()
        XCTAssertEqual(model.selectionState?.name, "minecraft:stone")
        XCTAssertNil(model.selectionObject)
    }

    func testReadFailureHasItsCauseAndCoordinatesAndRetryKeepsTheSameSelectionAndHistory() async throws {
        let reader = Reader()
        await reader.fail(true)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-failure")) { try await reader.read($0) }
        let editing = EditingSession(document: document) { _ in }
        let log = IssueLog(directory: nil)
        editing.issues = log
        editing.select(.init(first, first))
        await editing.waitForSelection()
        XCTAssertTrue(editing.selectionModel.informationUnavailable)
        XCTAssertEqual(editing.selectionModel.informationFailure, "Broken selected column")
        XCTAssertEqual(editing.selectionIdentity?.title, "Unavailable block")
        XCTAssertTrue(editing.selectionIdentity?.detail.contains("Broken selected column") == true)
        XCTAssertTrue(log.issues.contains { $0.text == "Unable to read selected block at 0, 0, 0: Broken selected column" })
        let version = editing.selectionModel.targetVersion
        let before = await document.history()
        await reader.fail(false)
        editing.reloadSelectionInformation()
        XCTAssertNil(editing.selectionModel.selectionState)
        XCTAssertNil(editing.selectionModel.informationFailure)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectionIdentity?.title, "Chest")
        XCTAssertFalse(editing.selectionModel.informationUnavailable)
        XCTAssertEqual(editing.selectionModel.selectionObject?["Marker"], .long(9_007_199_254_740_993))
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        let after = await document.history()
        XCTAssertEqual(after.entries, before.entries)
        XCTAssertFalse(editing.statusModel.isDirty)
        await editing.finish()
    }

    func testLateFailureFromThePreviousBlockCannotReplaceTheCurrentDataOrReachIssues() async throws {
        let started = expectation(description: "Previous block read started")
        let reader = Reader(held: first.column, started: started)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-late-error")) { try await reader.read($0) }
        let model = EditingSelectionModel()
        let log = IssueLog(directory: nil)
        model.issues = log
        model.selected = .init(a: first, b: first)
        model.updateInformation(document: document, shapes: nil)
        let old = model.information.task
        await fulfillment(of: [started], timeout: 5)
        model.selected = .init(a: second, b: second)
        model.updateInformation(document: document, shapes: nil)
        await model.information.wait()
        XCTAssertEqual(model.selectionState?.name, "minecraft:stone")
        await reader.release()
        await old?.value
        XCTAssertEqual(model.selectionState?.name, "minecraft:stone")
        XCTAssertNil(model.selectionObject)
        XCTAssertNil(model.informationFailure)
        XCTAssertTrue(log.issues.isEmpty)
    }

    func testMissingDataAndKnownAirStayDistinctAndCancellationIsNeutral() async throws {
        for kind in 0..<3 {
            let model = EditingSelectionModel()
            let log = IssueLog(directory: nil)
            model.issues = log
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-unavailable-\(kind)")) { address in
                if kind == 0 { return nil }
                if kind == 1 { return Self.source(address, air: true) }
                throw CancellationError()
            }
            model.selected = .init(a: first, b: first)
            model.updateInformation(document: document, shapes: nil)
            await model.information.wait()
            XCTAssertEqual(model.informationUnavailable, kind == 0)
            XCTAssertEqual(model.selectionState == .air, kind == 1)
            XCTAssertTrue(log.issues.isEmpty)
        }
    }

    func testInfoShowsRetryForTheCurrentReadFailureAndRemovesItForTheNextBlock() async throws {
        let reader = Reader()
        await reader.fail(true)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-info-panel")) { try await reader.read($0) }
        let editing = EditingSession(document: document) { _ in }
        let session = DocumentSession(options: try LaunchOptions([]))
        editing.select(.init(first, first))
        await editing.waitForSelection()
        let host = NSHostingView(
            rootView: AnyView(
                SelectionInformationPanel(editing: editing, session: session).font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()))
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 360)
        await waitForLayout(host, when: { self.hasRetry(host) })
        XCTAssertTrue(session.issues.details.contains("Broken selected column"))
        await reader.fail(false)
        editing.select(.init(second, second))
        await editing.waitForSelection()
        await waitForLayout(host, when: { !self.hasRetry(host) && editing.selectionModel.selectionState?.name == "minecraft:stone" })
        XCTAssertFalse(hasRetry(host))
        host.rootView = AnyView(EmptyView())
        await editing.finish()
        await session.shutdown()
    }

    private func hasRetry(_ view: NSView) -> Bool {
        descendants(view).compactMap { $0 as? HoverHintTarget }.contains {
            $0.accessibilityHelp()?.hasPrefix("Retry\nRead this same selected instance again.") == true
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private nonisolated static func source(_ address: ColumnAddress, air: Bool = false) -> DocumentSource {
        let state = air ? BlockState.air : BlockState(name: address.x == 0 ? "minecraft:chest" : "minecraft:stone", properties: [:])
        let point = BlockPosition(x: address.x * 16, y: 0, z: address.z * 16)
        let objects: [BlockEntity] =
            air || address.x != 0
            ? []
            : [
                .init(position: point, data: .compound(["id": .string("minecraft:chest"), "Marker": .long(9_007_199_254_740_993)]))
            ]
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [state], indices: [UInt16](repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0,
            blockEntities: objects)
        return DocumentSource(column: column, digest: Data([UInt8(truncatingIfNeeded: address.x)]))
    }

    private actor Reader {
        var failed = false
        let held: ColumnAddress?
        let started: XCTestExpectation?
        var announced = false
        var pending: [CheckedContinuation<Void, Never>] = []

        init(held: ColumnAddress? = nil, started: XCTestExpectation? = nil) {
            self.held = held
            self.started = started
        }

        func fail(_ value: Bool) { failed = value }

        func read(_ address: ColumnAddress) async throws -> DocumentSource {
            if address == held {
                if !announced {
                    announced = true
                    started?.fulfill()
                }
                await withCheckedContinuation { pending.append($0) }
                throw WorldError.invalid("Late previous column failure")
            }
            if failed { throw WorldError.invalid("Broken selected column") }
            return SelectionInformationRecoveryTests.source(address)
        }

        func release() {
            let waiting = pending
            pending = []
            for value in waiting { value.resume() }
        }
    }
}
