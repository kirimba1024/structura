import XCTest
import WorldModel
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

    func testApplicationDoesNotRetainIndependentIsolationBesideItsSource() throws {
        var root: DocumentSession? = DocumentSession(options: try LaunchOptions([]))
        var source: DocumentSession? = DocumentSession(options: try LaunchOptions([]),application: root!.application)
        var isolated: DocumentSession? = DocumentSession(options: try LaunchOptions([]),application: root!.application)
        weak var sourceReference = source
        weak var isolatedReference = isolated
        weak var application = root?.application
        root?.workshopDocument = source
        root?.isolatedDocument = isolated
        XCTAssertEqual(root?.workshop.documents.count,2)
        source = nil; isolated = nil; root = nil
        XCTAssertNil(sourceReference)
        XCTAssertNil(isolatedReference)
        XCTAssertNil(application)
    }

    func testReplacingTheCurrentStructureReleasesThePreviousEditor() async throws {
        var owner: DocumentSession? = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        var previous: DocumentSession? = DocumentSession(options: try LaunchOptions([]),application: owner!.application)
        owner?.workshopDocument = previous
        weak var previousReference = previous
        weak var ownerReference = owner
        weak var applicationReference = owner?.application
        previous = nil
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [.air],indices: [0],objects: [])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Virtual.nbt")
        try await owner!.workshop.create(value,to: file,newStructure: true)
        XCTAssertTrue(previousReference == nil)
        XCTAssertEqual(owner?.workshop.documents.count,1)
        await owner?.shutdown()
        owner = nil
        XCTAssertNil(ownerReference)
        XCTAssertNil(previousReference)
        XCTAssertNil(applicationReference)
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
