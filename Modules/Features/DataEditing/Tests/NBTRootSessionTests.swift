import Concurrency
import Darwin
import DataEditing
import Diagnostics
import Document
import Formats
import Foundation
import Synchronization
import WorldModel
import XCTest

@MainActor final class NBTRootSessionTests: XCTestCase {
    func testFormsAndPathsShareOneDecodeAndAcceptedTypedChangesReuseTheirResult() async throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_NBT_FIELD_MEASUREMENT"] == "1" else {
            return try await sharedForms()
        }
        let before = cpuMilliseconds()
        let (result, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in try await self.sharedForms() }
        let cpu = cpuMilliseconds() - before
        try result.get()
        let report: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier, "cpu_ms": cpu, "memory": memory.fields]
        print("A12_NBT_PROCESS " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }

    private func sharedForms() async throws {
        let worker = WorkPool(name: "Shared form root", count: 1)
        for bytes in [64 << 10, 1 << 20] {
            let decodes = Mutex(0)
            let roots = NBTRootSession { text, check in
                decodes.withLock { $0 += 1 }
                return try SNBT.decode(text, check: check)
            }
            let fields = NBTFieldSession(worker: worker, roots: roots)
            let properties = NBTPropertiesInputSession(worker: worker, roots: roots)
            let sections = NBTSectionSession()
            let inventory = InventoryInputSession(roots: roots)
            let payload = Array(repeating: "'" + String(repeating: "x", count: 1024) + "'", count: bytes / 1024).joined(separator: ",")
            var text =
                "{Health:20f,Foreign:9007199254740993L,Empty:[],Items:[{Slot:0b,id:'minecraft:stone',count:3}],EnderItems:[],Payload:[" + payload + "]}"
            let before = ProcessMemory.read()
            let start = ContinuousClock.now
            let document = try await roots.read(text, worker: worker)
            let targets = try await worker.run { try InventoryTargets.read(document, entities: false, includeEquipment: true) }
            XCTAssertFalse(targets.isEmpty)
            let ready = start.duration(to: .now)
            var formsReady = ready
            for cycle in 0..<20 {
                let gridRoot = try await roots.read(text, worker: worker)
                let key = cycle.isMultiple(of: 2) ? "Items" : "EnderItems"
                let grid = try await worker.run {
                    try InventoryGridData(document: gridRoot, key: key, path: [], player: false, equipment: false, dataVersion: 3955)
                }
                XCTAssertEqual(grid.entries.count, key == "Items" ? 1 : 0)
                XCTAssertEqual(grid.slots.count, 27)
                await properties.refresh(text, dataVersion: 3955)
                await fields.refresh(text, search: "")
                await sections.refresh(text, entities: false, worker: worker, roots: roots)
                if cycle == 0 { formsReady = start.duration(to: .now) }
            }
            XCTAssertEqual(decodes.withLock { $0 }, 1)
            let switches = start.duration(to: .now)
            let updatesStarted = ContinuousClock.now
            var outputBytes = 0
            for step in 1...10 {
                text = try await fields.replacing(text, at: [.key("Health")], with: String(20 - step), player: false)
                outputBytes += text.utf8.count
                await fields.refresh(text, search: "Health")
                await properties.refresh(text, dataVersion: 3955)
                await sections.refresh(text, entities: false, worker: worker, roots: roots)
                let root = try await roots.read(text, worker: worker)
                let grid = try await worker.run {
                    try InventoryGridData(document: root, key: "Items", path: [], player: false, equipment: false, dataVersion: 3955)
                }
                XCTAssertEqual(grid.entries.count, 1)
                XCTAssertEqual(root["Health"], .float(Float(20 - step)))
                XCTAssertEqual(fields.rows.map(\.label), ["Health"])
                XCTAssertFalse(properties.fields.isEmpty)
                XCTAssertEqual(decodes.withLock { $0 }, 1)
            }
            let updates = updatesStarted.duration(to: .now)
            let inventoryRoot = try await roots.read(text, worker: worker)
            let editor = inventory.editor(key: "Items", path: [], dataVersion: 3955)
            editor.reconcile(entries: [0: try XCTUnwrap(inventoryRoot["Items"]?.items.first)], owner: try InventoryOwner(root: inventoryRoot, path: []))
            editor.countText = "9"
            editor.acceptInput(source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", current: { text }, accept: { text = $0 })
            await editor.waitUntilIdle()
            XCTAssertFalse(editor.hasInputChanges, editor.message)
            let updated = try await roots.read(text, worker: worker)
            XCTAssertEqual(updated["Items"]?.items.first?["count"], .int(9))
            XCTAssertEqual(updated["Foreign"], .long(9_007_199_254_740_993))
            XCTAssertEqual(updated["Empty"], document["Empty"])
            XCTAssertEqual(updated["Health"], .float(10))
            XCTAssertEqual(updated["Payload"], document["Payload"])
            XCTAssertEqual(decodes.withLock { $0 }, 1)
            let milliseconds: (Duration) -> Double = { Double($0.components.seconds) * 1000 + Double($0.components.attoseconds) / 1e15 }
            let report: [String: Any] = [
                "payload_bytes": bytes, "initial_root_ms": milliseconds(ready), "initial_forms_ms": milliseconds(formsReady),
                "initial_switches": 20, "initial_switches_ms": milliseconds(switches), "field_updates": 10, "field_updates_ms": milliseconds(updates),
                "field_output_utf8_bytes": outputBytes, "root_decode_calls": decodes.withLock { $0 },
                "memory_before": before?.fields as Any? ?? NSNull(), "memory_after": ProcessMemory.read()?.fields as Any? ?? NSNull(),
            ]
            print("A12_NBT_SAMPLE " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
        }
    }

    private func cpuMilliseconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
    }

    func testConcurrentReadersShareWorkExactBytesInvalidateAndInvalidRawHasNoRoot() async throws {
        let calls = Mutex(0)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Decode started")
        let roots = NBTRootSession { text, check in
            let count = calls.withLock { value in
                value += 1
                return value
            }
            if count == 1 {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
            return try SNBT.decode(text, check: check)
        }
        let worker = WorkPool(name: "Coalesced root", count: 1)
        let composed = "{Foreign:'\u{e9}'}"
        let first = Task { try await roots.read(composed, worker: worker) }
        await fulfillment(of: [started], timeout: 5)
        let second = Task { try await roots.read(composed, worker: worker) }
        await Task.yield()
        gate.signal()
        let firstValue = try await first.value
        let secondValue = try await second.value
        XCTAssertEqual(firstValue, secondValue)
        XCTAssertEqual(calls.withLock { $0 }, 1)
        let decomposed = "{Foreign:'e\u{301}'}"
        let next = try await roots.read(decomposed, worker: worker)
        XCTAssertTrue(next["Foreign"]?.text?.utf8.elementsEqual("e\u{301}".utf8) == true)
        XCTAssertEqual(calls.withLock { $0 }, 2)
        do {
            _ = try await roots.read("{invalid", worker: worker)
            XCTFail("Invalid Raw was accepted")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertNil(roots.root)
        XCTAssertNil(roots.source)
    }

    func testReturningToCachedSourceRejectsTheSupersededRead() async throws {
        try await returningToCachedSource(whileReading: "{value:2}")
    }

    func testReturningToCachedSourceRejectsTheSupersededError() async throws {
        try await returningToCachedSource(whileReading: "{invalid")
    }

    private func returningToCachedSource(whileReading pending: String) async throws {
        let source = "{value:1}"
        let calls = Mutex(0)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Superseded decode held")
        let roots = NBTRootSession { text, check in
            calls.withLock { $0 += 1 }
            if text == pending {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
            return try SNBT.decode(text, check: check)
        }
        let worker = WorkPool(name: "Return to cached NBT", count: 1)
        let published = try await roots.read(source, worker: worker)
        let revision = roots.revision
        let stale = Task { try await roots.read(pending, worker: worker) }
        defer {
            stale.cancel()
            gate.signal()
        }
        await fulfillment(of: [started], timeout: 5)
        let returned = try await roots.read(source, worker: worker)
        XCTAssertEqual(returned, published)
        XCTAssertEqual(roots.revision, revision)
        XCTAssertEqual(calls.withLock { $0 }, 2)
        gate.signal()
        do {
            _ = try await stale.value
            XCTFail("A superseded read returned data")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(roots.root, published)
        XCTAssertEqual(roots.source, source)
        XCTAssertEqual(roots.revision, revision)
    }

    func testOnlyTheCurrentDraftRetainsItsPreparedRoot() async throws {
        let drafts = NBTDraftSession()
        let worker = WorkPool(name: "Root lifetime", count: 1)
        var retained: [NBTDraftSession.Draft] = []
        for index in 0..<20 {
            let text = "{Foreign:99L,Payload:'" + String(repeating: "x", count: 64 << 10) + "'}"
            let draft = drafts.install(.block(BlockPosition(x: index, y: 0, z: 0)), revision: 0, text: text, reload: false)
            _ = try await draft.tree.roots.read(text, worker: worker)
            retained.append(draft)
            XCTAssertTrue(draft.inventory.roots === draft.tree.roots)
            XCTAssertTrue(draft.properties.roots === draft.tree.roots)
            XCTAssertEqual(retained.filter { $0.tree.roots.root != nil }.count, 1)
        }
        drafts.deactivate()
        XCTAssertTrue(retained.allSatisfy { $0.tree.roots.root == nil })
    }

    func testCancellingOneReaderKeepsTheSharedReadAndCurrentPresentationAvailable() async throws {
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Shared decode held")
        let roots = NBTRootSession { text, check in
            if text == "{value:2}" {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
            return try SNBT.decode(text, check: check)
        }
        let worker = WorkPool(name: "Shared reader cancellation", count: 1)
        _ = try await roots.read("{value:1}", worker: worker)
        let first = Task { try await roots.read("{value:2}", worker: worker) }
        await fulfillment(of: [started], timeout: 5)
        let second = Task { try await roots.read("{value:2}", worker: worker) }
        await Task.yield()
        XCTAssertEqual(roots.root?["value"], .int(1))
        first.cancel()
        gate.signal()
        do {
            _ = try await first.value
            XCTFail("Cancelled reader returned data")
        } catch { XCTAssertTrue(error is CancellationError) }
        let accepted = try await second.value
        XCTAssertEqual(accepted["value"], .int(2))
        XCTAssertEqual(roots.root, accepted)
    }
}
