import TestSupport
import Voxel
import Meshing
import WorldModel
import WorldFiles
@testable import WorldModel
import XCTest

final class PlayerStorageTests: XCTestCase {
    func testDedicatedServerNamesComeFromTheServerRootAndLocalNamesTakePrecedence() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let server = scenario.world.appendingPathComponent("server")
        let world = server.appendingPathComponent("world")
        try FileManager.default.createDirectory(at: world,withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: world.appendingPathComponent("playerdata"),withIntermediateDirectories: true)
        try scenario.original.write(to: world.appendingPathComponent("playerdata/"+scenario.player.id+".dat"))
        try FileManager.default.copyItem(at: scenario.world.appendingPathComponent("level.dat"),to: world.appendingPathComponent("level.dat"))
        let serverCache = server.appendingPathComponent("usercache.json")
        let localCache = world.appendingPathComponent("usercache.json")
        let serverBytes = try JSONSerialization.data(withJSONObject: [["uuid":scenario.player.id.uppercased(),"name":"ServerBuilder"]])
        try serverBytes.write(to: serverCache)
        XCTAssertEqual(try PlayerStorage.list(world).map(\.name),["ServerBuilder"])
        try JSONSerialization.data(withJSONObject: [["uuid":scenario.player.id,"name":"WorldBuilder"]]).write(to: localCache)
        XCTAssertEqual(try PlayerStorage.list(world).map(\.name),["WorldBuilder"])
        try Data("broken cache".utf8).write(to: localCache)
        XCTAssertEqual(try PlayerStorage.list(world).map(\.name),["ServerBuilder"])
        XCTAssertEqual(try Data(contentsOf: serverCache),serverBytes)
        XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent("playerdata/"+scenario.player.id+".dat")),scenario.original)
    }

    func testSavingRemovesOnlyTemporaryWritesWhoseRecordedProcessIsGone() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let parent = scenario.file.deletingLastPathComponent()
        let dead = parent.appendingPathComponent(".structura-write-2147483647-"+UUID().uuidString)
        let active = parent.appendingPathComponent(".structura-write-\(ProcessInfo.processInfo.processIdentifier)-"+UUID().uuidString)
        let legacy = parent.appendingPathComponent(".structura-write-"+UUID().uuidString)
        let malformed = parent.appendingPathComponent(".structura-write-2147483647-keep-me")
        let linked = parent.appendingPathComponent(".structura-write-2147483647-"+UUID().uuidString)
        let original = Data("unfinished temporary write".utf8)
        for file in [dead,active,legacy,malformed] { try original.write(to: file) }
        try FileManager.default.createSymbolicLink(at: linked,withDestinationURL: scenario.file)
        try scenario.save()
        try scenario.verify()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dead.path))
        for file in [active,legacy,malformed] { XCTAssertEqual(try Data(contentsOf: file),original) }
        XCTAssertTrue(try linked.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    }

    func testAnUnreadableProfileDoesNotHideHealthyPlayersOrDisappearSilently() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let broken = scenario.file.deletingLastPathComponent().appendingPathComponent("broken.dat")
        let bytes = Data("damaged NBT".utf8)
        try bytes.write(to: broken)
        let catalog = try PlayerStorage.catalog(scenario.world)
        XCTAssertEqual(catalog.items.map(\.file),[scenario.player.file])
        XCTAssertEqual(catalog.issues.map { $0.file.lastPathComponent },[broken.lastPathComponent])
        let issue = try XCTUnwrap(catalog.issues.first)
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: issue.file.path,andPath: broken.path))
        XCTAssertFalse(issue.message.isEmpty)
        XCTAssertEqual(try Data(contentsOf: broken),bytes)
    }

    func testAnUnreadableLocalProfileStillAllowsStandaloneProfilesAndCancellation() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let file = scenario.world.appendingPathComponent("level.dat")
        try Data("damaged level.dat".utf8).write(to: file)
        let catalog = try PlayerStorage.catalog(scenario.world)
        XCTAssertEqual(catalog.items.map(\.file),[scenario.player.file])
        XCTAssertEqual(catalog.issues.map(\.file),[file.resolvingSymlinksInPath()])
        XCTAssertThrowsError(try PlayerStorage.catalog(scenario.world,check: { throw CancellationError() })) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testOversizedStandaloneAndLocalProfilesKeepHealthyPlayersAndSourceFiles() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let files = [scenario.world.appendingPathComponent("level.dat"),scenario.file.deletingLastPathComponent().appendingPathComponent("oversized.dat")]
        for file in files {
            try Data().write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 64 << 20)
            try handle.close()
        }
        let catalog = try PlayerStorage.catalog(scenario.world)
        XCTAssertEqual(catalog.items.map(\.file),[scenario.player.file])
        XCTAssertEqual(Set(catalog.issues.map { $0.file.resolvingSymlinksInPath().path }),Set(files.map { $0.resolvingSymlinksInPath().path }))
        XCTAssertTrue(catalog.issues.allSatisfy { $0.message.contains("8 MiB") })
        XCTAssertEqual(try Data(contentsOf: scenario.file),scenario.original)
        for file in files { XCTAssertEqual(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,64 << 20) }
    }

    func testPlayerFileOutsideTheWorldIsRejectedWithoutChangingEitherWorld() throws {
        let scenario = try PlayerSaveScenario(nested: false),other = try makeTestWorld()
        defer { scenario.remove(); try? FileManager.default.removeItem(at: other) }
        let original = scenario.player
        let foreign = PlayerData(id: original.id,name: original.name,file: original.file,world: other,
            nested: original.nested,root: original.root,player: original.player,digest: original.digest,dataVersion: original.dataVersion)
        XCTAssertThrowsError(try PlayerStorage.save(foreign,scenario.updated))
        XCTAssertEqual(try Data(contentsOf: scenario.file),scenario.original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.appendingPathComponent(".structura").path))
    }

    func testAnEarlierPlayerRecordWithACanonicalFileAndWorldAliasSavesTheSameFile() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let original = scenario.player
        let aliased = PlayerData(id: original.id,name: original.name,file: original.file,world: scenario.world,
            nested: original.nested,root: original.root,player: original.player,digest: original.digest,dataVersion: original.dataVersion)
        try PlayerStorage.save(aliased,scenario.updated)
        try scenario.verify()
    }

    func testBothPlayerContainersSaveTypedUnknownFieldsWithoutBackups() throws {
        for nested in [true,false] {
            let scenario = try PlayerSaveScenario(nested: nested)
            defer { scenario.remove() }
            try scenario.save()
            try scenario.verify()
            let saved = try Data(contentsOf: scenario.file)
            XCTAssertThrowsError(try scenario.save())
            XCTAssertEqual(try Data(contentsOf: scenario.file),saved)
        }
    }

}
