import Concurrency
import Document
import Formats
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class MultiFileSaveFailureTests: XCTestCase {
    func testEveryFailureBeforeAnInstallKeepsWholeFilesAndRetryFinishesPOIAndEntities() async throws {
        try await failures(after: false)
    }

    func testEveryFailureAfterAnInstallKeepsReceiptsDirtyHistoryAndRetryFinishesTheSave() async throws {
        try await failures(after: true)
    }

    private func failures(after: Bool) async throws {
        for version in [3465,3955] {
            for index in 0..<4 {
                let label = "DataVersion \(version), install \(index), after \(after)"
                let fixture = try SaveWorldFixture(version: version); defer { fixture.remove() }
                let fault = SaveFault(index: index,after: after)
                let document = fixture.document(backing: FaultBacking(backing: .world(fixture.world),fault: fault))
                try await fixture.edit(document)
                let paths = ["region/r.0.0.mca","region/r.1.0.mca","poi/r.0.0.mca","entities/r.0.0.mca"]
                let before = try Dictionary(uniqueKeysWithValues: paths.map { (fixture.world.appendingPathComponent($0),try Data(contentsOf: fixture.world.appendingPathComponent($0))) })
                do { _ = try await document.save(); XCTFail("Expected injected failure: \(label)") }
                catch {
                    if index > 0 || after {
                        let failure = try XCTUnwrap(error as? SaveInstallationFailure,label)
                        let backing = DocumentPersistence.world(fixture.world)
                        let actual = try Dictionary(uniqueKeysWithValues: [SaveWorldFixture.first,SaveWorldFixture.second].map { ($0,try XCTUnwrap(backing.source($0)).digest) })
                        XCTAssertEqual(failure.installation.sources,actual,label)
                    } else { XCTAssertTrue(error is SaveFault.Failure,label) }
                }
                XCTAssertEqual(fault.writes.count,4,label)
                let installed = Array(fault.writes.prefix(index+(after ? 1 : 0))).map(\.savedChange)
                let installedFiles = await document.savedFiles
                XCTAssertEqual(installedFiles,SavedFileChange.merging([],with: installed),label)
                for write in fault.writes {
                    let actual = try Data(contentsOf: write.file)
                    XCTAssertTrue(actual == before[write.file] || actual == write.data,label+" "+write.file.lastPathComponent)
                }
                let status = await document.status(),history = await document.history()
                XCTAssertTrue(status.isDirty,label); XCTAssertTrue(status.canUndo,label); XCTAssertFalse(status.saving,label)
                XCTAssertEqual(history.cursor,3,label); XCTAssertEqual(history.entries.count,3,label)
                let ids = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(SaveWorldFixture.first)).column.entities.compactMap { EntityIdentity($0.data) }
                XCTAssertEqual(Set(ids.map(\.words)),Set([[1,2,3,4],[5,6,7,8]]),label)
                _ = try await document.save()
                let saved = await document.status()
                XCTAssertFalse(saved.isDirty,label); XCTAssertTrue(saved.canUndo,label)
                let allFiles = await document.savedFiles
                XCTAssertEqual(allFiles,SavedFileChange.merging([],with: fault.writes.map(\.savedChange)),label)
                XCTAssertFalse(allFiles.contains { $0.file == fixture.profile },label)
                let reader = AnvilReader(world: fixture.world)
                XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1,1,1),SaveWorldFixture.glass,label)
                XCTAssertEqual(try reader.read(SaveWorldFixture.second)?.sections[0]?.state(1,1,1),SaveWorldFixture.glass,label)
                XCTAssertEqual(try fixture.root(folder: "poi")["Sections"]?["0"]?["Valid"],.byte(0),label)
                XCTAssertEqual(try fixture.root(folder: "poi")["Sections"]?["1"]?["Valid"],.byte(1),label)
                var parent = try SaveWorldFixture.fields(fixture.parent); parent["CustomName"] = .string("{\"text\":\"Updated\"}")
                XCTAssertEqual(try fixture.root(folder: "entities")["Entities"],.list(type: 10,[.compound(parent)]),label)
                XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))),fixture.neighborPayload,label)
                XCTAssertEqual(try Data(contentsOf: fixture.profile),fixture.profileBytes,label)
                let files = FileManager.default.enumerator(at: fixture.world,includingPropertiesForKeys: nil)
                while let file = files?.nextObject() as? URL { XCTAssertFalse(file.lastPathComponent.hasPrefix(".structura-write-"),label) }
                _ = try await document.travel(to: 0,id: UUID()); _ = try await document.save()
                XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1,1,1).name,"minecraft:stone",label)
                XCTAssertEqual(try fixture.root(folder: "entities")["Entities"],.list(type: 10,[fixture.parent]),label)
            }
        }
    }
}

private final class SaveFault: Sendable {
    struct Failure: Error {}
    private struct State { var writes: [FileWrite] = []; var fired = false }
    private let state = Mutex(State())
    let index: Int
    let after: Bool
    var writes: [FileWrite] { state.withLock { $0.writes } }
    init(index: Int,after: Bool) { self.index = index; self.after = after }
    func prepared(_ writes: [FileWrite]) { state.withLock { if $0.writes.isEmpty { $0.writes = writes } } }
    func install(_ write: FileWrite) throws {
        let fails = state.withLock { state in
            guard !state.fired,state.writes[index].file == write.file else { return false }
            state.fired = true; return true
        }
        if fails,!after { throw Failure() }
        try write.install()
        if fails { throw Failure() }
    }
}

private struct FaultBacking: DocumentBacking {
    let backing: DocumentPersistence
    let fault: SaveFault
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress:Data]) throws { try backing.checkSources(expected) }
    func prepare(view: DocumentView,sources: [ColumnAddress:Data],progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        let prepared = try XCTUnwrap(backing.prepare(view: view,sources: sources,progress: progress) as? DocumentWrite)
        fault.prepared(prepared.writes)
        return DocumentWrite(backing: backing,writes: prepared.writes,lease: prepared.lease,plan: prepared.plan,installFile: fault.install)
    }
}
