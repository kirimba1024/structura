import XCTest
import CryptoKit
@testable import Structura

final class BackupTests: XCTestCase {
    func testForeignNativeManifestCannotRedirectRestorationToAnotherWorld() async throws {
        let first = try makeTestWorld(),second = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        let (document,draft) = try await document(first),point = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(point,point),with: glass,id: UUID())
        _ = try await document.save()
        await WorldBackups.maintenance.waitUntilIdle()
        let backup = try XCTUnwrap(WorldBackups.list(document: first,isWorld: true,draft: draft).first)
        let manifest = backup.copies.deletingLastPathComponent().appendingPathComponent("manifest.json")
        let original = try Data(contentsOf: manifest),otherRegion = second.appendingPathComponent("region/r.0.0.mca")
        let otherBytes = try Data(contentsOf: otherRegion)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        fields["document"] = second.resolvingSymlinksInPath().path
        fields["root"] = second.resolvingSymlinksInPath().path
        try JSONSerialization.data(withJSONObject: fields).write(to: manifest)
        XCTAssertTrue(WorldBackups.list(document: first,isWorld: true,draft: draft).isEmpty)
        XCTAssertEqual(try Data(contentsOf: otherRegion),otherBytes)
        try original.write(to: manifest)
        XCTAssertEqual(WorldBackups.list(document: first,isWorld: true,draft: draft).count,1)
    }

    func testPythonPagedBackupRestoresSharedPagesPermissionsAndRemovesCreatedFiles() throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let original = try preparePagedBackup(world: world,replacement: other)
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let backup = try XCTUnwrap(WorldBackups.list(document: world,isWorld: true,draft: draft).first)
        XCTAssertTrue(try WorldBackups.review(backup).restorable)
        XCTAssertEqual(try WorldBackups.restore(backup),2)
        let region = world.appendingPathComponent("region/r.0.0.mca")
        XCTAssertEqual(try Data(contentsOf: region),original)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: region.path)[.posixPermissions] as? Int,0o640)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.appendingPathComponent("region/r.1.0.mca").path))
    }

    func testDamagedPythonBackupPageCannotChangeOriginalFiles() throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        _ = try preparePagedBackup(world: world,replacement: other)
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let backup = try XCTUnwrap(WorldBackups.list(document: world,isWorld: true,draft: draft).first)
        let page = try XCTUnwrap(backup.pages["region/r.0.0.mca"]?.pages.first)
        try Data([1,2,3]).write(to: backup.pageDirectory.appendingPathComponent(page))
        let region = world.appendingPathComponent("region/r.0.0.mca"),before = try Data(contentsOf: region)
        XCTAssertFalse(try WorldBackups.review(backup).restorable)
        XCTAssertThrowsError(try WorldBackups.restore(backup))
        XCTAssertEqual(try Data(contentsOf: region),before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: world.appendingPathComponent("region/r.1.0.mca").path))
    }

    private func preparePagedBackup(world: URL,replacement: URL) throws -> Data {
        let path = "region/r.0.0.mca",region = world.appendingPathComponent(path)
        var original = try Data(contentsOf: region)
        original.count = 1 << 20
        let folder = world.appendingPathComponent(".structura/backup-blobs")
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x",$0) }.joined() }
        var pages: [String] = []
        for offset in stride(from: 0,to: original.count,by: 64 << 10) {
            let data = Data(original[offset..<min(original.count,offset+(64 << 10))]),key = hash(data)
            try data.write(to: folder.appendingPathComponent(key))
            pages.append(key)
        }
        let after = try Data(contentsOf: replacement.appendingPathComponent(path))
        try after.write(to: region)
        let created = Data([1,2,3])
        try created.write(to: world.appendingPathComponent("region/r.1.0.mca"))
        let backup = world.appendingPathComponent(".structura/backups/20261004T010000.000000Z-save-fixture")
        try FileManager.default.createDirectory(at: backup,withIntermediateDirectories: true)
        let manifest: [String: Any] = ["schema_version":3,"kind":"save","phase":"complete","world":"/old/world/path",
            "files":[path:hash(original),"region/r.1.0.mca":NSNull()],"after":[path:hash(after),"region/r.1.0.mca":hash(created)],
            "chunks":[path:["size":original.count,"mode":0o640,"pages":pages]]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: backup.appendingPathComponent("manifest.json"))
        return original
    }

    private let address = ColumnAddress(x: 0,z: 0)
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])

    private func document(_ world: URL) async throws -> (WorldDocument,DocumentDraft) {
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        let store = WorldStore(world: world)
        let value = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world),sourcesChanged: { await store.refresh($0,affected: $1) }) { try await store.documentSource($0) }
        try await value.restore()
        return (value,draft)
    }

    private func block(_ world: URL,x: Int) throws -> BlockState? {
        try AnvilReader(world: world).read(address)?.sections[0]?.state(x,1,1)
    }

    func testNativeBackupsRestoreAndTheRestoreItselfCanBeUndone() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let (document,draft) = try await document(world)
        for x in [1,2] {
            _ = try await document.fill(BlockSelection(BlockPosition(x: x,y: 1,z: 1),BlockPosition(x: x,y: 1,z: 1)),with: glass,id: UUID())
            _ = try await document.save()
        }
        var backups = WorldBackups.list(document: world,isWorld: true,draft: draft)
        XCTAssertEqual(backups.count,2); XCTAssertFalse(backups[0].legacy)
        let review = try WorldBackups.review(backups[0])
        XCTAssertTrue(review.restorable); XCTAssertTrue(review.changed.isEmpty)
        XCTAssertEqual(try WorldBackups.restore(backups[0]),1)
        XCTAssertEqual(try block(world,x: 1),glass); XCTAssertEqual(try block(world,x: 2),stone)
        backups = WorldBackups.list(document: world,isWorld: true,draft: draft)
        XCTAssertEqual(backups.count,3)
        XCTAssertEqual(try WorldBackups.restore(backups[0]),1)
        XCTAssertEqual(try block(world,x: 2),glass)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
    }

    func testSavesKeepRecentBackupsAndEveryOriginalWithoutStagedCopies() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let (document,draft) = try await document(world)
        let original = try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca"))
        for x in 0..<12 {
            _ = try await document.fill(BlockSelection(BlockPosition(x: x,y: 1,z: 1),BlockPosition(x: x,y: 1,z: 1)),with: glass,id: UUID())
            _ = try await document.save()
        }
        await WorldBackups.maintenance.waitUntilIdle()
        let backups = WorldBackups.list(document: world,isWorld: true,draft: draft)
        XCTAssertEqual(backups.count,WorldBackups.recentKept+1,backups.map { "\($0.date): \($0.files.map(\.path))" }.joined(separator: "\n"))
        XCTAssertEqual(try Data(contentsOf: backups.last!.copy(of: "region/r.0.0.mca")),original)
        for backup in backups { XCTAssertFalse(FileManager.default.fileExists(atPath: backup.copies.deletingLastPathComponent().appendingPathComponent("new").path)) }
        XCTAssertEqual(try WorldBackups.restore(backups.last!),1)
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca")),original)
    }

    func testRestoreNamesExternalChangesAndBacksThemUpFirst() async throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let (document,draft) = try await document(world),p = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await document.save()
        let region = world.appendingPathComponent("region/r.0.0.mca"),external = other.appendingPathComponent("region/r.0.0.mca")
        try FileManager.default.removeItem(at: region); try FileManager.default.copyItem(at: external,to: region)
        let backup = try XCTUnwrap(WorldBackups.list(document: world,isWorld: true,draft: draft).first)
        XCTAssertEqual(try WorldBackups.review(backup).changed,["region/r.0.0.mca"])
        _ = try WorldBackups.restore(backup)
        XCTAssertEqual(try block(world,x: 1),stone)
        let saved = try XCTUnwrap(WorldBackups.list(document: world,isWorld: true,draft: draft).first)
        XCTAssertEqual(try Data(contentsOf: saved.copy(of: "region/r.0.0.mca")),try Data(contentsOf: external))
    }

    func testLegacyBackupRestoresOriginalsAndRemovesCreatedFiles() throws {
        let world = try makeTestWorld(),other = try makeTestWorld(block: "minecraft:dirt")
        defer { try? FileManager.default.removeItem(at: world); try? FileManager.default.removeItem(at: other) }
        let region = world.appendingPathComponent("region/r.0.0.mca"),created = world.appendingPathComponent("region/r.1.0.mca")
        let backup = world.appendingPathComponent(".structura/backups/20260910T215657.955835Z-save-df6ef916")
        try FileManager.default.createDirectory(at: backup.appendingPathComponent("region"),withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: region,to: backup.appendingPathComponent("region/r.0.0.mca"))
        let original = try Data(contentsOf: region)
        try FileManager.default.removeItem(at: region); try FileManager.default.copyItem(at: other.appendingPathComponent("region/r.0.0.mca"),to: region)
        try Data([1,2,3]).write(to: created)
        func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x",$0) }.joined() }
        let manifest: [String: Any] = ["schema_version": 2,"kind": "save","phase": "complete","world": world.path,
            "files": ["region/r.0.0.mca": hex(original)],
            "after": ["region/r.0.0.mca": hex(try Data(contentsOf: region)),"region/r.1.0.mca": hex(Data([1,2,3]))],
            "installed": ["region/r.0.0.mca","region/r.1.0.mca"]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: backup.appendingPathComponent("manifest.json"))
        let draft = DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))
        let listed = try XCTUnwrap(WorldBackups.list(document: world,isWorld: true,draft: draft).first)
        XCTAssertTrue(listed.legacy); XCTAssertEqual(listed.files.count,2)
        XCTAssertEqual(listed.date,Date(timeIntervalSince1970: 1_789_077_417))
        XCTAssertTrue(try WorldBackups.review(listed).changed.isEmpty)
        XCTAssertEqual(try WorldBackups.restore(listed),2)
        XCTAssertEqual(try Data(contentsOf: region),original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: created.path))
        let undo = try XCTUnwrap(WorldBackups.list(document: world,isWorld: true,draft: draft).first { !$0.legacy })
        _ = try WorldBackups.restore(undo)
        XCTAssertEqual(try Data(contentsOf: created),Data([1,2,3]))
    }

    func testDamagedBackupIsRejectedWithoutTouchingTheWorld() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let (document,draft) = try await document(world),p = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(p,p),with: glass,id: UUID())
        _ = try await document.save()
        let backup = try XCTUnwrap(WorldBackups.list(document: world,isWorld: true,draft: draft).first)
        try Data([0]).write(to: backup.copy(of: "region/r.0.0.mca"))
        XCTAssertEqual(try WorldBackups.review(backup).damaged,["region/r.0.0.mca"])
        let current = try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca"))
        XCTAssertThrowsError(try WorldBackups.restore(backup))
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca")),current)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        XCTAssertEqual(WorldBackups.list(document: world,isWorld: true,draft: draft).count,1)
    }
}
