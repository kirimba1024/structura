import Concurrency
import DataEditing
import Document
import Editing
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceSaveFailureTests: XCTestCase {
    func testEverySaveAllFailureKeepsWholeFilesUUIDsAndDirtyStateAndRetryConverges() async throws {
        for version in [3465, 3955] {
            for reverse in [false, true] {
                for cleared in [false, true] {
                    for after in [false, true] {
                        for index in 0..<6 {
                            let fixture = try WorkspaceFailureFixture(version: version, reverse: reverse, index: index, after: after)
                            defer { fixture.remove() }
                            try await fixture.prepare(cleared: cleared)
                            let label = "version \(version), reverse \(reverse), clear \(cleared), after \(after), install \(index)"
                            do {
                                try await fixture.save()
                                XCTFail("Expected injected failure: " + label)
                            } catch { XCTAssertFalse(error.localizedDescription.isEmpty, label) }
                            try fixture.verifyWholeFiles(label)
                            XCTAssertTrue(fixture.world.identities.isSubset(of: try fixture.world.savedIdentities()), label)
                            let status = await fixture.document.status()
                            let history = await fixture.document.history()
                            XCTAssertTrue(status.isDirty, label)
                            XCTAssertEqual(status.canUndo, !cleared, label)
                            XCTAssertEqual(history.entries.count, cleared ? 0 : 3, label)
                            XCTAssertEqual(fixture.players.hasUnsavedChanges, index == 0, label)
                            try await fixture.save()
                            let saved = await fixture.document.status()
                            XCTAssertFalse(saved.isDirty, label)
                            XCTAssertFalse(fixture.players.hasUnsavedChanges, label)
                            try fixture.verifySaved(label)
                            await fixture.editing.finish()
                        }
                    }
                }
            }
        }
    }
}

@MainActor private final class WorkspaceFailureFixture {
    let world: EntityRegionMoveFixture
    let fault: FileInstallFault
    let document: WorldDocument
    let editing: EditingSession
    let players: PlayerSession
    let profile: NBT
    let updated: NBT
    let files: [URL]
    let before: [URL: Data?]

    init(version: Int, reverse: Bool, index: Int, after: Bool) throws {
        world = try EntityRegionMoveFixture(version: version, reverse: reverse)
        let world = world
        fault = FileInstallFault(index: index, after: after)
        let fault = fault
        let backing = WorkspaceFailureBacking(backing: .world(world.base.world), fault: fault)
        document = world.base.document(backing: backing)
        editing = EditingSession(document: document) { _ in }
        profile = .compound([
            "DataVersion": .int(Int32(version)), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(8.25), .double(70.5), .double(-9.75)]),
            "test:profile": SaveWorldFixture.typed, "Inventory": .list(type: 10, []),
        ])
        var fields = try SaveWorldFixture.fields(profile)
        fields["Pos"] = .list(type: 6, [.double(9.25), .double(70.5), .double(-9.75)])
        updated = .compound(fields)
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(Int32(version)), "LevelName": .string("Save all fixture")])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.base.world.appendingPathComponent("level.dat"))
        try Deflater.encode(NBTWriter.encode(profile), gzip: true).write(to: world.base.profile)
        let worker = WorkPool(name: "Save all fault profile", count: 1)
        players = PlayerSession(write: { player, text in
            try await worker.run { try PlayerStorage.save(player, SNBT.decode(text).preservingEmptyListTypes(from: player.player), installFile: fault.install) }
        })
        files =
            [world.base.profile]
            + ["region/r.0.0.mca", "region/r.1.0.mca", "poi/r.0.0.mca", "entities/r.0.0.mca", "entities/r.1.0.mca"].map {
                world.base.world.appendingPathComponent($0)
            }
        before = try Dictionary(uniqueKeysWithValues: files.map { ($0.resolvingSymlinksInPath(), try Self.bytes($0)) })
    }

    func prepare(cleared: Bool) async throws {
        try await world.edit(document)
        if cleared {
            let revision = await document.revision
            _ = try await document.clearHistory(revision: revision, id: UUID())
        }
        await editing.refreshStatus()
        players.world = world.base.world
        let loaded = await players.reload()
        XCTAssertTrue(loaded, players.status)
        players.text = try SNBT.encode(updated)
    }

    func save() async throws { try await WorkspaceSave.run([.init(editing: editing, players: players)]) {} }

    func verifyWholeFiles(_ label: String) throws {
        for file in files {
            let key = file.resolvingSymlinksInPath()
            let actual = try Self.bytes(file)
            let old = before[key] ?? nil
            let prepared = fault.writes.first { $0.file.resolvingSymlinksInPath() == key }
            XCTAssertTrue(actual == old || prepared.map { actual == $0.data } == true, label + " " + file.lastPathComponent)
        }
    }

    func verifySaved(_ label: String) throws {
        let reader = AnvilReader(world: world.base.world)
        XCTAssertEqual(try reader.read(SaveWorldFixture.first)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass, label)
        XCTAssertEqual(try reader.read(SaveWorldFixture.second)?.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass, label)
        XCTAssertEqual(try world.base.root(folder: "poi")["Sections"]?["0"]?["Valid"], .byte(0), label)
        XCTAssertTrue(try reader.documentSource(world.source)?.column.entities.isEmpty == true, label)
        XCTAssertEqual(
            try reader.documentSource(world.target)?.column.entities.map(\.data), try WorldEntity.read(.list(type: 10, [world.moved])).map(\.data), label)
        XCTAssertEqual(try PlayerStorage.list(world.base.world).first?.player, updated, label)
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(SaveWorldFixture.neighbor))), world.base.neighborPayload, label)
        let enumerator = FileManager.default.enumerator(at: world.base.world, includingPropertiesForKeys: nil)
        while let file = enumerator?.nextObject() as? URL { XCTAssertFalse(file.lastPathComponent.hasPrefix(".structura-write-"), label) }
    }

    private static func bytes(_ file: URL) throws -> Data? { FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil }
    func remove() { world.remove() }
}

private struct WorkspaceFailureBacking: DocumentBacking {
    let backing: DocumentPersistence
    let fault: FileInstallFault
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }
    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        let prepared = try XCTUnwrap(backing.prepare(view: view, sources: sources, progress: progress) as? DocumentWrite)
        fault.prepared(prepared.writes)
        return DocumentWrite(backing: backing, writes: prepared.writes, lease: prepared.lease, plan: prepared.plan, installFile: fault.install)
    }
}
