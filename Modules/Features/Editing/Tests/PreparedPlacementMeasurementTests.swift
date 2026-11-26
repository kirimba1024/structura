import Darwin
import Document
import Foundation
import Meshing
import WorldModel
import XCTest

@testable import Editing

@MainActor final class PreparedPlacementMeasurementTests: XCTestCase {
    func testApplyWhileContextUploadIsHeld() async throws {
        guard let mode = ProcessInfo.processInfo.environment["STRUCTURA_PREPARED_PLACEMENT_MEASURE"] else {
            throw XCTSkip("Set STRUCTURA_PREPARED_PLACEMENT_MEASURE for explicit measurements")
        }
        let fixtureName = ProcessInfo.processInfo.environment["STRUCTURA_PREPARED_PLACEMENT_SIZE"] ?? "large"
        guard ["rebuild", "prepared"].contains(mode), ["small", "large"].contains(fixtureName) else { return XCTFail("Invalid measurement input") }
        let began = expectation(description: "Exact command ready, context upload held")
        let gate = PreparedPlacementUploadGate([2: began])
        let fixture = PreparedPlacementFixture(gate: gate, size: fixtureName == "small" ? SIMD3(repeating: 1) : SIMD3(64, 32, 64))
        defer { Task { await fixture.finish() } }
        let editing = fixture.editing
        try await fixture.start()
        await fulfillment(of: [began], timeout: 15)
        let shown = try XCTUnwrap(editing.presentedPreview)
        let identifier = try XCTUnwrap(shown.edit?.identifier)
        if mode == "rebuild" {
            editing.presentPreview(
                PreviewPresentation(
                    proposal: shown.proposal, shape: shown.shape, render: shown.render, pivot: shown.pivot,
                    generation: shown.generation, isPlacementBody: true))
        }
        let reads = await fixture.source.reads
        var before = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        let start = DispatchTime.now().uptimeNanoseconds
        editing.apply()
        await editing.waitForAction()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        var after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        let sourceReads = await fixture.source.reads - reads
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        if mode == "prepared" {
            XCTAssertEqual(history.entries.first?.commandID, identifier)
        } else {
            XCTAssertNotEqual(history.entries.first?.commandID, identifier)
        }
        let value = try await editing.document.readSelection(fixture.destination)
        XCTAssertTrue(value.hasSameBlocks(as: fixture.value))
        XCTAssertEqual(value.objects.first?.data["Foreign"], fixture.value.objects.first?.data["Foreign"])
        let snapshot = await editing.document.snapshot()
        let digest = snapshot.stateDigest.map { String(format: "%02x", $0) }.joined()
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(fixture.destination)
        let status = await editing.document.status()
        XCTAssertTrue(undone.palette.allSatisfy(\.isAir))
        XCTAssertFalse(status.isDirty)
        let cpu =
            Double(after.ru_utime.tv_sec - before.ru_utime.tv_sec + after.ru_stime.tv_sec - before.ru_stime.tv_sec)
            + Double(after.ru_utime.tv_usec - before.ru_utime.tv_usec + after.ru_stime.tv_usec - before.ru_stime.tv_usec) / 1e6
        let result: [String: Any] = [
            "mode": mode, "fixture": fixtureName, "cells": fixture.value.indices.count,
            "wall_ms": elapsed, "cpu_ms": cpu * 1000, "source_requests": sourceReads,
            "peak_rss_bytes": after.ru_maxrss, "state_digest": digest, "pid": ProcessInfo.processInfo.processIdentifier,
        ]
        print("PREPARED_PLACEMENT_MEASUREMENT " + String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
        await fixture.finish()
    }
}
