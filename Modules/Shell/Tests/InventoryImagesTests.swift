import Assets
import Concurrency
import Darwin
import DataEditing
import DataUI
import Diagnostics
import Document
import Formats
import Meshing
import Synchronization
import TestSupport
import WorldModel
import XCTest

@MainActor final class InventoryImagesTests: XCTestCase {
    func testRealSlotsAreReadyBeforeImagesAndChangingTexturesKeepsPendingCount() async throws {
        try await realInventory()
    }

    private func realInventory() async throws {
        let materials = try TestResources.materials()
        let worker = InventoryInputSession.worker
        let input = InventoryInputSession()
        let names = [
            "stone", "dirt", "grass_block", "apple", "diamond", "emerald", "gold_ingot", "iron_ingot", "coal", "stick", "oak_log", "oak_planks",
            "glass", "chest", "crafting_table", "furnace", "bread", "carrot", "potato", "wheat", "bow", "arrow", "diamond_sword", "diamond_pickaxe",
            "iron_helmet", "bucket", "experience_bottle",
        ].map { "minecraft:" + $0 }
        let nodes = names.enumerated().map { index, name in NBT.compound(["Slot": .byte(Int8(index)), "id": .string(name), "count": .int(1)]) }
        let text = try SNBT.encode(.compound(["Items": .list(type: 10, nodes), "Foreign": .long(99)]))
        let before = ProcessMemory.read()
        let cpu = clock()
        let start = ContinuousClock.now
        let root = try await input.roots.read(text, worker: worker)
        let grid = try await worker.run {
            try InventoryGridData(document: root, key: "Items", path: [], player: false, equipment: false, dataVersion: 3955)
        }
        let dataReady = start.duration(to: .now)
        XCTAssertEqual(grid.entries.count, 27)
        XCTAssertEqual(grid.slots.count, 27)
        let editor = input.editor(key: "Items", path: [], dataVersion: 3955)
        editor.reconcile(entries: grid.entries, owner: grid.owner)
        editor.countText = "9"
        let images = InventoryImages()
        await images.refresh(names, materials: materials)
        let lastIcon = start.duration(to: .now)
        XCTAssertEqual(images.prepared.count, 27)
        let warmStart = ContinuousClock.now
        await images.refresh(names, materials: materials)
        let warm = warmStart.duration(to: .now)
        let changed = MaterialLibrary(textures: [TexturePixels(name: "changed", rgba: [UInt8](repeating: 255, count: 1024))], layers: [:])
        XCTAssertNotEqual(changed.fingerprint, materials.fingerprint)
        await images.refresh(names, materials: changed)
        XCTAssertEqual(editor.countText, "9")
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertEqual(grid.entries.count, 27)
        XCTAssertEqual(input.roots.source, text)
        print(
            "AUD11-31 real 27 items: data ready \(dataReady), last icon \(lastIcon), warm \(warm), CPU seconds \(Double(clock() - cpu) / Double(CLOCKS_PER_SEC)), images \(images.images.count), before \(before?.fields ?? [:]), after \(ProcessMemory.read()?.fields ?? [:])"
        )
    }

    func testInputRunsBetweenIconBatchesAndWarmImagesDoNotRepeatWork() async throws {
        try await inputBetweenBatches()
    }

    private func inputBetweenBatches() async throws {
        let materials = try TestResources.materials()
        let worker = WorkPool(name: "Inventory images and input", count: 1)
        let calls = Mutex<[String]>([])
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "First icon started")
        let images = InventoryImages(worker: worker) { name, _ in
            let count = calls.withLock { values in
                values.append(name)
                return values.count
            }
            if count == 1 {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
            return name == "item-9" ? nil : RasterImage(width: 1, height: 1, pixels: [255, 255, 255, 255])
        }
        let names = (0..<27).map { "item-\($0)" }
        let before = ProcessMemory.read()
        let start = ContinuousClock.now
        let refresh = Task { await images.refresh(names, materials: materials) }
        await fulfillment(of: [started], timeout: 5)
        let inputStart = ContinuousClock.now
        let input = Task { try await worker.run { calls.withLock { $0.count } } }
        for _ in 0..<1000 where worker.outstanding < 2 { await Task.yield() }
        XCTAssertEqual(worker.outstanding, 2)
        XCTAssertTrue(images.images.isEmpty)
        gate.signal()
        let renderedBeforeInput = try await input.value
        let inputWait = inputStart.duration(to: .now)
        XCTAssertLessThanOrEqual(renderedBeforeInput, 2)
        await refresh.value
        XCTAssertEqual(images.prepared.count, 27)
        XCTAssertEqual(images.images.count, 26)
        XCTAssertEqual(calls.withLock { $0.count }, 27)
        let cold = start.duration(to: .now)
        await images.refresh(names, materials: materials)
        XCTAssertEqual(calls.withLock { $0.count }, 27)
        let editor = InventorySlotSession(worker: worker)
        editor.countText = "9"
        editor.item = "minecraft:diamond"
        await images.refresh(names, materials: nil)
        XCTAssertTrue(images.images.isEmpty)
        await images.refresh(names, materials: materials)
        XCTAssertEqual(editor.countText, "9")
        XCTAssertEqual(editor.item, "minecraft:diamond")
        XCTAssertEqual(calls.withLock { $0.count }, 54)
        print(
            "AUD11-31 27 icons: cold \(cold), queued input wait \(inputWait), icons ahead of input \(renderedBeforeInput), warm extra calls 0, before \(before?.fields ?? [:]), after \(ProcessMemory.read()?.fields ?? [:])"
        )
    }

    func testClosingTheViewRejectsLateIconsAndBoundsTheRetainedCache() async throws {
        let materials = try TestResources.materials()
        let worker = WorkPool(name: "Cancelled inventory images", count: 1)
        let started = expectation(description: "Image blocked")
        let gate = DispatchSemaphore(value: 0)
        let images = InventoryImages(worker: worker) { _, _ in
            started.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return RasterImage(width: 1, height: 1, pixels: [255, 255, 255, 255])
        }
        let task = Task { await images.refresh(["blocked"], materials: materials) }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        await task.value
        XCTAssertTrue(images.images.isEmpty)
        gate.signal()
        let bounded = InventoryImages(worker: worker) { _, _ in RasterImage(width: 1, height: 1, pixels: [0, 0, 0, 255]) }
        for page in 0..<3 { await bounded.refresh((0..<200).map { "page-\(page)-\($0)" }, materials: materials) }
        XCTAssertLessThanOrEqual(bounded.prepared.count, 256)
        XCTAssertLessThanOrEqual(bounded.images.count, 256)
        XCTAssertTrue(images.images.isEmpty)
    }

    func testAFileFailureDoesNotHideOtherIconsAndRetriesWithoutReloadingConfirmedAbsence() async throws {
        let materials = try TestResources.materials()
        let calls = Mutex<[String: Int]>([:])
        let images = InventoryImages { name, _ in
            let attempt = calls.withLock { counts in
                let next = counts[name, default: 0] + 1
                counts[name] = next
                return next
            }
            if name == "broken", attempt == 1 { throw WorldError.invalid("Inventory icon refused") }
            if name == "empty" { return nil }
            return RasterImage(width: 1, height: 1, pixels: [30, 60, 90, 255])
        }
        let names = ["broken", "empty", "good"]
        await images.refresh(names, materials: materials)
        XCTAssertEqual(images.prepared, Set(["empty", "good"]))
        XCTAssertEqual(Set(images.images.keys), Set(["good"]))
        XCTAssertTrue(images.failures["broken"]?.contains("Inventory icon refused") == true)
        await images.refresh(names, materials: materials)
        XCTAssertEqual(images.prepared, Set(names))
        XCTAssertEqual(Set(images.images.keys), Set(["broken", "good"]))
        XCTAssertTrue(images.failures.isEmpty)
        XCTAssertEqual(calls.withLock { $0 }, ["broken": 2, "empty": 1, "good": 1])
    }

    func testMalformedPixelsAreAnErrorAndLoaderCancellationRemainsNeutral() async throws {
        let materials = try TestResources.materials()
        let malformed = InventoryImages { _, _ in RasterImage(width: 1, height: 1, pixels: []) }
        await malformed.refresh(["broken"], materials: materials)
        XCTAssertTrue(malformed.images.isEmpty)
        XCTAssertTrue(malformed.prepared.isEmpty)
        XCTAssertTrue(malformed.failures["broken"]?.contains("invalid pixels") == true)
        let cancelled = InventoryImages { _, _ in throw CancellationError() }
        await cancelled.refresh(["cancelled"], materials: materials)
        XCTAssertTrue(cancelled.images.isEmpty)
        XCTAssertTrue(cancelled.prepared.isEmpty)
        XCTAssertTrue(cancelled.failures.isEmpty)
    }

    func testRepeatedFailedPagesRemainBoundedAlongWithSuccessfulImages() async throws {
        let materials = try TestResources.materials()
        let images = InventoryImages { _, _ in throw WorldError.invalid("Icon unavailable") }
        for page in 0..<3 {
            let names = (0..<200).map { "page-\(page)-\($0)" }
            await images.refresh(names, materials: materials)
            XCTAssertEqual(Set(images.failures.keys), Set(names))
            XCTAssertTrue(images.images.isEmpty)
            XCTAssertTrue(images.prepared.isEmpty)
            XCTAssertLessThanOrEqual(images.failures.count, 256)
        }
    }
}
