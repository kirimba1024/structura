import Document
import XCTest

@testable import Shell

final class ChangedFilesTests: XCTestCase {
    func testServerListIncludesDimensionAndProfilePathsAndSeparatesDeletedPayloads() {
        let root = URL(fileURLWithPath: "/server copy/world")
        let server = root.deletingLastPathComponent()
        let region = root.appendingPathComponent("region/r.-1.0.mca")
        let payload = root.appendingPathComponent("region/c.-1.0.mcc")
        let profile = root.appendingPathComponent("playerdata/player.dat")
        let nether = server.appendingPathComponent("world_nether/DIM-1/entities/r.0.0.mca")
        let files = [
            SavedFileChange(file: region), SavedFileChange(file: payload, removed: true),
            SavedFileChange(file: profile), SavedFileChange(file: nether),
        ]
        let list = ChangedFilesList(files: files, root: root)
        XCTAssertEqual(list.root, server)
        XCTAssertEqual(list.written, ["world/playerdata/player.dat", "world/region/r.-1.0.mca", "world_nether/DIM-1/entities/r.0.0.mca"])
        XCTAssertEqual(list.removed, ["world/region/c.-1.0.mcc"])
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list.paths(list.written), "world/playerdata/player.dat\nworld/region/r.-1.0.mca\nworld_nether/DIM-1/entities/r.0.0.mca\n")
        XCTAssertTrue(list.text.contains("Folder: /server copy\n"))
        XCTAssertTrue(list.text.contains("Deleted files:\nworld/region/c.-1.0.mcc\n"))
    }

    func testLaterSaveReplacesADeletionWithoutDuplicatingOrDroppingOtherFiles() {
        let root = URL(fileURLWithPath: "/world")
        let file = root.appendingPathComponent("region/c.0.0.mcc")
        let region = SavedFileChange(file: root.appendingPathComponent("region/r.0.0.mca"))
        let first = SavedFileChange.merging([], with: [region, SavedFileChange(file: file, removed: true)])
        let latest = SavedFileChange.merging(first, with: [SavedFileChange(file: file), region])
        let list = ChangedFilesList(files: latest, root: root)
        XCTAssertEqual(list.written, ["region/c.0.0.mcc", "region/r.0.0.mca"])
        XCTAssertTrue(list.removed.isEmpty)
        XCTAssertEqual(list.count, 2)
        XCTAssertTrue(ChangedFilesList(files: []).text.isEmpty)
    }
}
