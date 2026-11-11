import Concurrency
import Darwin
import Document
import Formats
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class LocalSaveTests: XCTestCase {
    func testOneNewColumnAfterOneHundredSavedColumnsPreparesAndRefreshesOnlyThatColumn() async throws {
        let world = try makeWorld(columns: 101)
        defer { try? FileManager.default.removeItem(at: world) }
        let trace = LocalSaveTrace()
        let backing = LocalSaveBacking(backing: .world(world), trace: trace)
        let document = WorldDocument(world: world, persistence: backing, sourcesChanged: { _, columns in trace.refreshed(columns) }) {
            trace.read()
            return try backing.source($0)
        }
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let edits = (0..<100).map { x in
            let point = BlockPosition(x: x * 16 + 1, y: 1, z: 1)
            return RegionEdit(selection: BlockSelection(point, point), state: glass)
        }
        _ = try await document.edit(Array(edits.prefix(50)), label: "First fifty", id: UUID())
        _ = try await document.edit(Array(edits.dropFirst(50)), label: "Next fifty", id: UUID())
        _ = try await document.save()
        let reader = AnvilReader(world: world)
        let first = ColumnAddress(x: 0, z: 0)
        let retained = try AnvilReader.payload(XCTUnwrap(reader.source(first)))
        let point = BlockPosition(x: 1601, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(point, point), with: glass, id: UUID())
        trace.reset()
        var before = rusage()
        var after = rusage()
        XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
        let started = ProcessInfo.processInfo.systemUptime
        let change = try await document.save()
        let milliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
        XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
        let measured = trace.snapshot
        let cpu =
            Double(after.ru_utime.tv_sec - before.ru_utime.tv_sec + after.ru_stime.tv_sec - before.ru_stime.tv_sec) * 1000
            + Double(after.ru_utime.tv_usec - before.ru_utime.tv_usec + after.ru_stime.tv_usec - before.ru_stime.tv_usec) / 1000
        let report: [String: Any] = [
            "scenario": "100 saved columns, then one new column", "elapsed_ms": milliseconds,
            "cpu_ms": cpu, "peak_rss_bytes": after.ru_maxrss, "peak_rss_growth_bytes": after.ru_maxrss - before.ru_maxrss,
            "source_reader_calls": measured.reads, "conflict_sources": measured.sources, "prepared_columns": measured.columns,
            "files_prepared": measured.files, "prepared_bytes": measured.bytes, "refreshed_columns": measured.refreshed.count,
            "affected_columns": change.affected.count,
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        print("LOCAL_SAVE_MEASUREMENT " + String(decoding: data, as: UTF8.self))
        if let path = ProcessInfo.processInfo.environment["STRUCTURA_LOCAL_SAVE_REPORT"] { try data.write(to: URL(fileURLWithPath: path)) }
        XCTAssertEqual(measured.sources, 101)
        XCTAssertEqual(measured.columns, 1)
        XCTAssertEqual(measured.refreshed, [point.column])
        XCTAssertEqual(change.affected, Set([point.column] + point.column.neighbors))
        XCTAssertEqual(measured.files, 1)
        XCTAssertEqual(try reader.read(point.column)?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(first))), retained)
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        _ = try await document.undo(id: UUID())
        trace.reset()
        _ = try await document.save()
        XCTAssertEqual(trace.snapshot.refreshed, [point.column])
        XCTAssertEqual(try reader.read(point.column)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertEqual(try reader.read(first)?.sections[0]?.state(1, 1, 1), glass)
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try reader.read(point.column)?.sections[0]?.state(1, 1, 1), glass)
    }

    func testAnExternalChangeToAPreviouslySavedColumnStillRejectsTheNextSave() async throws {
        let world = try makeWorld(columns: 2)
        defer { try? FileManager.default.removeItem(at: world) }
        let backing = DocumentPersistence.world(world)
        let reader = AnvilReader(world: world)
        let document = WorldDocument(world: world, persistence: backing) { try backing.source($0) }
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 17, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(first, first), with: .air, id: UUID())
        _ = try await document.save()
        _ = try await document.fill(BlockSelection(second, second), with: .air, id: UUID())
        var decoder = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(first.column))))
        var fields = try SaveWorldFixture.fields(decoder.read())
        fields["external"] = .long(9_007_199_254_740_993)
        try AnvilWriter.write([first.column: NBTWriter.encode(.compound(fields))], to: world.appendingPathComponent("region"))
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let external = try Data(contentsOf: file)
        do {
            _ = try await document.save()
            XCTFail("A saved column lost its source conflict protection")
        } catch { XCTAssertTrue(error.localizedDescription.lowercased().contains("changed")) }
        XCTAssertEqual(try Data(contentsOf: file), external)
        XCTAssertEqual(try reader.read(second.column)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
    }

    func testPartialSaveThenUndoToTheSavedCheckpointStillRestoresTheInstalledColumn() async throws {
        let world = try makeWorld(columns: 2)
        defer { try? FileManager.default.removeItem(at: world) }
        let trace = LocalSaveTrace()
        let fault = FileInstallFault(index: 1, after: true)
        let backing = LocalSaveBacking(backing: .world(world), trace: trace, fault: fault)
        let document = WorldDocument(world: world, persistence: backing, sourcesChanged: { _, columns in trace.refreshed(columns) }) { try backing.source($0) }
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 17, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(first, first), with: .air, id: UUID())
        _ = try await document.save()
        _ = try await document.fill(BlockSelection(second, second), with: .air, id: UUID())
        do {
            _ = try await document.save()
            XCTFail("Expected a late installation failure")
        } catch { XCTAssertTrue(error is SaveInstallationFailure) }
        XCTAssertEqual(try AnvilReader(world: world).read(second.column)?.sections[0]?.state(1, 1, 1), .air)
        _ = try await document.undo(id: UUID())
        let pending = await document.status()
        XCTAssertTrue(pending.isDirty)
        trace.reset()
        _ = try await document.save()
        XCTAssertEqual(trace.snapshot.columns, 1)
        XCTAssertEqual(trace.snapshot.refreshed, [second.column])
        let reader = AnvilReader(world: world)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertEqual(try reader.read(first.column)?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(try reader.read(second.column)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
    }

    func testAnEditToAnotherColumnDuringSaveRemainsPendingAndIsSavedLocallyNext() async throws {
        let world = try makeWorld(columns: 3)
        defer { try? FileManager.default.removeItem(at: world) }
        let blocked = expectation(description: "The save pauses before loading its new baseline")
        let trace = LocalSaveTrace()
        let gate = LocalSaveReadGate(entered: blocked)
        let backing = LocalSaveBacking(backing: .world(world), trace: trace)
        let document = WorldDocument(world: world, persistence: backing, sourcesChanged: { _, columns in trace.refreshed(columns) }) {
            await gate.waitIfArmed()
            return try backing.source($0)
        }
        let points = (0..<3).map { BlockPosition(x: $0 * 16 + 1, y: 1, z: 1) }
        _ = try await document.fill(BlockSelection(points[0], points[0]), with: .air, id: UUID())
        _ = try await document.save()
        _ = try await document.fill(BlockSelection(points[1], points[1]), with: .air, id: UUID())
        await gate.arm()
        let save = Task { try await document.save() }
        await fulfillment(of: [blocked], timeout: 5)
        do { _ = try await document.fill(BlockSelection(points[2], points[2]), with: .air, id: UUID()) } catch {
            await gate.release()
            _ = try? await save.value
            throw error
        }
        await gate.release()
        _ = try await save.value
        let reader = AnvilReader(world: world)
        let pending = await document.status()
        XCTAssertTrue(pending.isDirty)
        XCTAssertEqual(try reader.read(points[1].column)?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(try reader.read(points[2].column)?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        trace.reset()
        _ = try await document.save()
        XCTAssertEqual(trace.snapshot.columns, 1)
        XCTAssertEqual(trace.snapshot.refreshed, [points[2].column])
        XCTAssertEqual(try reader.read(points[2].column)?.sections[0]?.state(1, 1, 1), .air)
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
    }

    private func makeWorld(columns: Int) throws -> URL {
        let world = try makeTestWorld()
        let reader = AnvilReader(world: world)
        var decoder = NBTReader(try AnvilReader.payload(XCTUnwrap(reader.source(.init(x: 0, z: 0)))))
        let template = try SaveWorldFixture.fields(decoder.read())
        var payloads: [ColumnAddress: Data] = [:]
        for x in 0..<columns {
            var fields = template
            fields["xPos"] = .int(Int32(x))
            fields["zPos"] = .int(0)
            fields["test:foreign"] = .compound(["long": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])])
            payloads[ColumnAddress(x: x, z: 0)] = try NBTWriter.encode(.compound(fields))
        }
        try AnvilWriter.write(payloads, to: world.appendingPathComponent("region"))
        return world
    }
}

private final class LocalSaveTrace: Sendable {
    struct State: Sendable {
        var reads = 0
        var sources = 0
        var columns = 0
        var files = 0
        var bytes = 0
        var refreshed = Set<ColumnAddress>()
    }
    private let state = Mutex(State())
    var snapshot: State { state.withLock { $0 } }
    func reset() { state.withLock { $0 = State() } }
    func read() { state.withLock { $0.reads += 1 } }
    func refreshed(_ columns: Set<ColumnAddress>) { state.withLock { $0.refreshed.formUnion(columns) } }
    func progress(_ step: LoadingStep) {
        if step.title == "Preparing changed columns" { state.withLock { $0.columns = max($0.columns, step.total ?? 0) } }
    }
    func prepared(_ value: DocumentWrite, sources: Int) {
        state.withLock {
            $0.sources = sources
            $0.files = value.writes.count
            $0.bytes = value.writes.reduce(0) { $0 + ($1.data?.count ?? 0) }
        }
    }
}

private struct LocalSaveBacking: DocumentBacking {
    let backing: DocumentPersistence
    let trace: LocalSaveTrace
    let fault: FileInstallFault?
    init(backing: DocumentPersistence, trace: LocalSaveTrace, fault: FileInstallFault? = nil) {
        self.backing = backing
        self.trace = trace
        self.fault = fault
    }
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }
    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        let prepared = try XCTUnwrap(
            backing.prepare(view: view, sources: sources) {
                trace.progress($0)
                progress($0)
            } as? DocumentWrite)
        trace.prepared(prepared, sources: sources.count)
        let value =
            fault.map { fault in
                DocumentWrite(
                    backing: prepared.backing, writes: prepared.writes, lease: prepared.lease, plan: prepared.plan,
                    savedBacking: prepared.savedBacking, installFile: fault.install)
            } ?? prepared
        return LocalSaveWrite(prepared: value, trace: trace, fault: fault)
    }
}

private struct LocalSaveWrite: PreparedDocumentSave {
    let prepared: DocumentWrite
    let trace: LocalSaveTrace
    let fault: FileInstallFault?
    func release() { prepared.release() }
    func install(sources: [ColumnAddress: Data], absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation {
        do { return wrapping(try prepared.install(sources: sources, absentVersions: absentVersions)) } catch let failure as SaveInstallationFailure {
            throw SaveInstallationFailure(installation: wrapping(failure.installation), cause: failure.cause)
        }
    }
    private func wrapping(_ value: SaveInstallation) -> SaveInstallation {
        guard let backing = value.backing as? DocumentPersistence else { return value }
        return SaveInstallation(backing: LocalSaveBacking(backing: backing, trace: trace, fault: fault), sources: value.sources, files: value.files)
    }
}

private actor LocalSaveReadGate {
    private var armed = false
    private var waiter: CheckedContinuation<Void, Never>?
    private let entered: XCTestExpectation
    init(entered: XCTestExpectation) { self.entered = entered }
    func arm() { armed = true }
    func waitIfArmed() async {
        guard armed else { return }
        armed = false
        await withCheckedContinuation {
            waiter = $0
            entered.fulfill()
        }
    }
    func release() {
        waiter?.resume()
        waiter = nil
    }
}
