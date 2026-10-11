import XCTest
@testable import Shell

@MainActor final class SessionOwnershipTests: XCTestCase {
    func testApplicationDoesNotRetainDocumentGraph() throws {
        var root: DocumentSession? = DocumentSession(options: try LaunchOptions([]))
        var child: DocumentSession? = DocumentSession(options: try LaunchOptions([]), application: root!.application)
        weak var rootReference = root
        weak var childReference = child
        weak var application = root?.application
        root?.workshopDocument = child
        XCTAssertTrue(root?.workshop.editor === child)
        XCTAssertTrue(child?.application === application)
        child = nil
        root = nil
        XCTAssertNil(rootReference)
        XCTAssertNil(childReference)
        XCTAssertNil(application)
    }

    func testClosingWorkshopKeepsPrimaryDocumentAndApplication() async throws {
        let root = DocumentSession(options: try LaunchOptions([]))
        var child: DocumentSession? = DocumentSession(options: try LaunchOptions([]), application: root.application)
        weak var childReference = child
        root.workshopDocument = child
        child = nil
        await root.workshop.close()
        XCTAssertNil(childReference)
        XCTAssertNil(root.workshop.editor)
        XCTAssertTrue(root.application.document === root)
        XCTAssertFalse(root.closing)
    }
}
