import Diagnostics
import Document
import Inspection
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IssueGroupingTests: XCTestCase {
    func testSearchGroupsKeepSaveVisibleAndJournalKeepsEveryDistinctChunk() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-issue-groups-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = IssueLog(directory: directory)
        let save = "Save: close this world in Minecraft before saving"
        log.report(save, code: "file.failed")
        for index in 0..<1000 {
            log.report(
                "Find · r.0.0.mca · chunk \(index%32), \(index/32): Bad NBT", code: "search.chunk.unreadable", operation: "find-1", group: "r.0.0.mca\nBad NBT")
            if index.isMultiple(of: 32) { await log.journal?.waitUntilIdle() }
        }
        await log.journal?.waitUntilIdle()
        XCTAssertEqual(log.issues.count, 2)
        XCTAssertEqual(log.issues.first?.text, save)
        let grouped = try XCTUnwrap(log.issues.last)
        XCTAssertEqual(grouped.occurrences, 1000)
        XCTAssertEqual(grouped.examples.count, 3)
        XCTAssertTrue(grouped.examples.first?.contains("chunk 0, 0") == true)
        XCTAssertTrue(grouped.examples.last?.contains("chunk 7, 31") == true)
        XCTAssertTrue(log.details.contains(save))
        XCTAssertTrue(log.details.contains("Occurrences:"))
        XCTAssertEqual(log.journal?.statistics.dropped, 0)
        let rows = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"), encoding: .utf8).split(separator: "\n")
            .map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]) }
        let chunks = rows.filter { $0["code"] == "search.chunk.unreadable" }
        XCTAssertEqual(chunks.count, 1000)
        XCTAssertEqual(Set(chunks.compactMap { $0["text"] }).count, 1000)
        XCTAssertTrue(chunks.allSatisfy { $0["operation_id"] == "find-1" && $0["group"] == "r.0.0.mca\nBad NBT" })
    }

    func testGroupsSeparateFilesReasonsAndRunsAndStayBoundedAfterClear() {
        let log = IssueLog(directory: nil, mode: .off)
        for operation in ["find-1", "find-2"] {
            for file in ["r.-1.0.mca", "r.0.0.mca"] {
                for reason in ["Bad NBT", "Invalid chunk length"] {
                    for index in 0..<10 {
                        log.report("\(file) · chunk \(index): \(reason)", code: "search.chunk.unreadable", operation: operation, group: file + "\n" + reason)
                    }
                }
            }
        }
        XCTAssertEqual(log.issues.count, 8)
        XCTAssertTrue(log.issues.allSatisfy { $0.occurrences == 10 && $0.examples.count == 3 })
        for index in 0..<100 { log.report("Other problem \(index)") }
        XCTAssertEqual(log.issues.count, IssueLog.capacity)
        log.clear()
        log.report("One again", code: "search.chunk.unreadable", operation: "find-1", group: "r.0.0.mca\nBad NBT")
        XCTAssertEqual(log.issues.count, 1)
        XCTAssertEqual(log.issues.first?.occurrences, 1)
        XCTAssertEqual(log.issues.first?.examples, ["One again"])
    }

    func testAThousandUnreadableChunksRemainOneIssueAndAnotherFindStartsANewGroup() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/grouped-search")) { _ in throw WorldError.invalid("Bad NBT") }
        let log = IssueLog(directory: nil, mode: .off)
        let search = ObjectSearchSession(document: document)
        log.report("Save refused", code: "file.failed")
        search.issues = log
        search.inSelection = true
        search.kind = .blocks
        for _ in 0..<2 {
            search.find(selection: BlockSelection(.zero, .init(x: 511, y: 15, z: 511)), cells: nil, center: .zero)
            await search.waitUntilIdle()
            XCTAssertEqual(search.result?.unavailableColumns, 1024)
            XCTAssertEqual(log.issues.last?.occurrences, 1024)
            XCTAssertTrue(log.issues.last?.text.contains("r.0.0.mca") == true)
        }
        XCTAssertEqual(log.issues.count, 3)
        XCTAssertEqual(log.issues.first?.text, "Save refused")
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
    }
}
