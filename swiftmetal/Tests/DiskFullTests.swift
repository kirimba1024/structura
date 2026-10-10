import XCTest
import Darwin
import Synchronization
@testable import Structura

final class DiskFullTests: XCTestCase {
    func testFullSharedWorldAndHistoryVolumeKeepsUndoAndRecoversBeforeRetry() async throws {
        let volume = try FullTestVolume(),source = try makeTestWorld()
        defer { volume.remove(); try? FileManager.default.removeItem(at: source) }
        let world = volume.directory.appendingPathComponent("world")
        try FileManager.default.copyItem(at: source,to: world)
        let draft = DocumentDraft(world: world,directory: volume.directory.appendingPathComponent("draft"))
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world)) {
            try await store.documentSource($0)
        }
        try await document.restore()
        let point = BlockPosition(x: 1,y: 1,z: 1),glass = BlockState(name: "minecraft:glass",properties: [:])
        _ = try await document.fill(BlockSelection(point,point),with: glass,id: UUID())
        let region = world.appendingPathComponent("region/r.0.0.mca"),original = try Data(contentsOf: region)
        let history = try draft.read(),exhausted = Mutex(false)
        do {
            _ = try await document.save { step in
                if step.title == "Recording saved changes" {
                    do { try volume.fill(); exhausted.withLock { $0 = true } }
                    catch { XCTFail(error.localizedDescription) }
                }
            }
            XCTFail("A full shared volume must reject the save checkpoint")
        } catch { XCTAssertTrue(FullTestVolume.isFull(error),error.localizedDescription) }
        XCTAssertTrue(exhausted.withLock { $0 })
        let status = await document.status()
        XCTAssertTrue(status.isDirty); XCTAssertTrue(status.canUndo)
        XCTAssertEqual(try draft.read()?.digest,history?.digest)
        if try Data(contentsOf: region) != original {
            XCTAssertTrue(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        }
        try volume.releaseSpace()
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        XCTAssertEqual(try Data(contentsOf: region),original)
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1,1,1),glass)
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1,1,1),BlockState(name: "minecraft:stone",properties: [:]))
    }

    func testFullHistoryVolumeAfterInstallationRollsBackWithoutMarkingEditsSaved() async throws {
        let volume = try FullTestVolume(),world = try makeTestWorld()
        defer { volume.remove(); try? FileManager.default.removeItem(at: world) }
        let draft = DocumentDraft(world: world,directory: volume.directory.appendingPathComponent("draft"))
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world),
            sourcesChanged: { await store.refresh($0,affected: $1) }) { try await store.documentSource($0) }
        try await document.restore()
        let point = BlockPosition(x: 1,y: 1,z: 1),glass = BlockState(name: "minecraft:glass",properties: [:])
        _ = try await document.fill(BlockSelection(point,point),with: glass,id: UUID())
        let region = world.appendingPathComponent("region/r.0.0.mca"),original = try Data(contentsOf: region)
        let history = try draft.read(),exhausted = Mutex(false)
        do {
            _ = try await document.save { step in
                if step.title == "Recording saved changes" {
                    do { try volume.fill(); exhausted.withLock { $0 = true } }
                    catch { XCTFail(error.localizedDescription) }
                }
            }
            XCTFail("A full history volume must reject the save checkpoint")
        } catch { XCTAssertTrue(FullTestVolume.isFull(error),error.localizedDescription) }
        XCTAssertTrue(exhausted.withLock { $0 })
        XCTAssertEqual(try Data(contentsOf: region),original)
        XCTAssertEqual(try draft.read()?.digest,history?.digest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        let status = await document.status()
        XCTAssertTrue(status.isDirty); XCTAssertTrue(status.canUndo)
        try volume.releaseSpace()
        _ = try await document.save()
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1,1,1),glass)
    }

    func testFullDestinationPreservesDraftAndSaveCanBeRetried() async throws {
        let volume = try FullTestVolume(),source = try makeTestWorld()
        let world = volume.directory.appendingPathComponent("world")
        defer { volume.remove(); try? FileManager.default.removeItem(at: source) }
        try FileManager.default.copyItem(at: source,to: world)
        let draft = DocumentDraft(world: world,directory: source.appendingPathComponent("draft"))
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world),
            sourcesChanged: { await store.refresh($0,affected: $1) }) { try await store.documentSource($0) }
        try await document.restore()
        let point = BlockPosition(x: 1,y: 1,z: 1),glass = BlockState(name: "minecraft:glass",properties: [:])
        _ = try await document.fill(BlockSelection(point,point),with: glass,id: UUID())
        let region = world.appendingPathComponent("region/r.0.0.mca"),original = try Data(contentsOf: region)
        let lease = try SaveLease(document: world,isWorld: true)
        lease.release()
        try volume.fill()
        do { _ = try await document.save(); XCTFail("A full destination must reject Save") }
        catch { XCTAssertTrue(FullTestVolume.isFull(error),error.localizedDescription) }
        XCTAssertEqual(try Data(contentsOf: region),original)
        let failed = await document.status()
        XCTAssertTrue(failed.isDirty); XCTAssertTrue(failed.canUndo)
        XCTAssertNil(try draft.read()?.archive.savedCursor)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.file.appendingPathExtension("save.json").path))
        try volume.releaseSpace()
        _ = try await document.save()
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1,1,1),glass)
        let saved = await document.status()
        XCTAssertFalse(saved.isDirty)
        let reopened = WorldDocument(world: world,draft: draft,persistence: DocumentPersistence.world(world)) { try await store.documentSource($0) }
        try await reopened.restore()
        _ = try await reopened.undo(id: UUID())
        _ = try await reopened.save()
        XCTAssertEqual(try Data(contentsOf: region).count,original.count)
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1,1,1),BlockState(name: "minecraft:stone",properties: [:]))
    }

    func testDiskFillsBetweenFileInstallsAndRecoveryRestoresEveryOriginal() throws {
        let volume = try FullTestVolume(),source = try makeTestWorld()
        let world = volume.directory.appendingPathComponent("world")
        defer { volume.remove(); try? FileManager.default.removeItem(at: source) }
        try FileManager.default.copyItem(at: source,to: world)
        let paths = ["level.dat","region/r.0.0.mca"]
        let metadata = Data(repeating: 3,count: 128 << 10)
        try metadata.write(to: world.appendingPathComponent(paths[0]))
        let originals = try paths.map { try Data(contentsOf: world.appendingPathComponent($0)) }
        let draft = DocumentDraft(world: world,directory: source.appendingPathComponent("draft"))
        var transaction = try FileTransaction(document: world,isWorld: true,draft: draft,paths: paths,lease: SaveLease(document: world,isWorld: true))
        for path in paths { try Data(repeating: 9,count: 128 << 10).write(to: transaction.staging.appendingPathComponent(path)) }
        try transaction.seal()
        do {
            try transaction.install { index in if index == 0 { try volume.fill() } }
            XCTFail("The second file must not fit on the full volume")
        } catch { XCTAssertTrue(FullTestVolume.isFull(error),error.localizedDescription) }
        XCTAssertNotEqual(try Data(contentsOf: world.appendingPathComponent(paths[0])),originals[0])
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(paths[1])),originals[1])
        XCTAssertThrowsError(try transaction.rollback()) { error in
            XCTAssertTrue(FullTestVolume.isFull(error),error.localizedDescription)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: transaction.journalFile.path))
        for (index,path) in paths.enumerated() {
            XCTAssertEqual(try Data(contentsOf: transaction.old.appendingPathComponent(path)),originals[index])
        }
        transaction.release()
        try volume.releaseSpace()
        try FileTransaction.recover(document: world,isWorld: true,draft: draft)
        for (index,path) in paths.enumerated() { XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(path)),originals[index]) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: transaction.journalFile.path))
        XCTAssertNil(try FileTransaction.recoverOrSetAside(document: world,isWorld: true,draft: draft))
    }
}

private final class FullTestVolume: Sendable {
    let directory: URL
    private var filler: URL { directory.appendingPathComponent("fill") }

    init() throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_DISK_FULL_VOLUME"] else {
            throw XCTSkip("Set STRUCTURA_DISK_FULL_VOLUME to a dedicated disposable volume of at most 64 MiB")
        }
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        var info = statfs()
        guard statfs(root.path,&info) == 0,info.f_blocks > 0,
              UInt64(info.f_bsize)*info.f_blocks <= 64 << 20 else {
            throw WorldError.invalid("Disk-full tests require a dedicated volume of at most 64 MiB")
        }
        directory = root.appendingPathComponent("structura-disk-full-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
    }

    func fill() throws {
        let descriptor = open(filler.path,O_CREAT|O_WRONLY|O_EXCL,0o600)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain,code: Int(errno)) }
        defer { close(descriptor) }
        let bytes = [UInt8](repeating: 0xa5,count: 4096)
        var written = 0,exhaustions = 0
        while written <= 64 << 20 {
            let count = bytes.withUnsafeBytes { Darwin.write(descriptor,$0.baseAddress,$0.count) }
            if count > 0 { written += count; exhaustions = 0; continue }
            if count == -1,errno == EINTR { continue }
            guard count == -1,errno == ENOSPC else { throw NSError(domain: NSPOSIXErrorDomain,code: Int(errno)) }
            while fcntl(descriptor,F_FULLFSYNC) == -1 {
                let code = errno
                if code == EINTR { continue }
                if code == ENOSPC { break }
                throw NSError(domain: NSPOSIXErrorDomain,code: Int(code))
            }
            exhaustions += 1
            if exhaustions == 4 { return }
        }
        throw WorldError.invalid("The disposable volume did not reach ENOSPC within 64 MiB")
    }

    static func isFull(_ error: Error) -> Bool {
        let value = error as NSError
        if value.domain == NSPOSIXErrorDomain,value.code == Int(ENOSPC) { return true }
        if value.domain == NSCocoaErrorDomain,value.code == NSFileWriteOutOfSpaceError { return true }
        return (value.userInfo[NSUnderlyingErrorKey] as? Error).map(isFull) ?? false
    }

    func releaseSpace() throws { try FileManager.default.removeItem(at: filler) }
    func remove() { try? FileManager.default.removeItem(at: directory) }
}
