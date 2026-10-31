import Inspection
import Assets
import Document
import WorldModel
import Foundation
import XCTest
import Combine
import CoreGraphics
@testable import Shell

@MainActor final class CursorPreviewCacheTests: XCTestCase {
    func testCurrentPreviewFailureIsReportedThroughItsInspectionOwner() async throws {
        let issues = IssueLog(directory: nil),inspection = SceneInspection()
        inspection.issues = issues
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-failure")) { _ in
            throw WorldError.invalid("Unreadable cursor chunk")
        }
        inspection.preview.update(CursorPreviewFixture.request(0),revision: 0,document: document,materials: CursorPreviewFixture.materials())
        await inspection.preview.waitUntilIdle()
        XCTAssertNil(inspection.preview.image)
        XCTAssertFalse(inspection.preview.running)
        XCTAssertTrue(inspection.preview.message.contains("Unreadable cursor chunk"))
        XCTAssertEqual(issues.issues.filter { $0.text.contains("Unreadable cursor chunk") }.count,1)
        inspection.preview.update(CursorPreviewFixture.request(0),revision: 0,document: document,materials: CursorPreviewFixture.materials())
        await inspection.preview.waitUntilIdle()
        XCTAssertEqual(issues.issues.count,1)
        inspection.preview.clear()
        XCTAssertTrue(inspection.preview.message.isEmpty)
    }

    func testCancellationAndAnEmptyPreviewDoNotReportAReadFailure() async throws {
        let issues = IssueLog(directory: nil),preview = CursorPreview()
        preview.issues = issues
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-cancelled")) { _ in throw CancellationError() }
        preview.update(CursorPreviewFixture.request(0),revision: 0,document: document,materials: CursorPreviewFixture.materials())
        await preview.waitUntilIdle()
        XCTAssertNil(preview.image); XCTAssertFalse(preview.running)
        XCTAssertTrue(preview.message.isEmpty); XCTAssertTrue(issues.issues.isEmpty)
        let empty = CursorPreviewFixture(state: .air)
        preview.update(CursorPreviewFixture.request(0),revision: 0,document: empty.document,materials: empty.resources)
        await preview.waitUntilIdle()
        XCTAssertNil(preview.image); XCTAssertNil(preview.model); XCTAssertFalse(preview.running)
        XCTAssertTrue(preview.message.isEmpty); XCTAssertTrue(issues.issues.isEmpty)
    }

    func testReturningToARejectsTheLateSuccessAndFailureOfB() async throws {
        for fails in [false,true] {
            let began = expectation(description: "Replacement held"),finished = expectation(description: "Replacement released")
            let gate = CursorPreviewReadGate(),issues = IssueLog(directory: nil)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-return")) { address in
                if address.x != 0 {
                    began.fulfill(); await gate.wait(); finished.fulfill()
                    if fails { throw WorldError.invalid("Retired cursor failure") }
                }
                return CursorPreviewFixture.source(address,state: address.x == 0 ? CursorPreviewFixture.stone : CursorPreviewFixture.dirt,objects: [])
            }
            let preview = CursorPreview(),materials = CursorPreviewFixture.materials()
            preview.issues = issues
            preview.update(CursorPreviewFixture.request(0),revision: 0,document: document,materials: materials)
            await preview.waitUntilIdle()
            let first = try XCTUnwrap(preview.image)
            preview.update(CursorPreviewFixture.request(32),revision: 0,document: document,materials: materials)
            await fulfillment(of: [began],timeout: 5)
            preview.update(CursorPreviewFixture.request(0),revision: 0,document: document,materials: materials)
            await preview.waitUntilIdle()
            XCTAssertTrue(preview.image === first)
            let late = expectation(description: "Retired cursor result must not publish"); late.isInverted = true
            let image = preview.$image.sink { if $0 !== first { late.fulfill() } }
            let errors = issues.$issues.sink { if !$0.isEmpty { late.fulfill() } }
            await gate.release(); await fulfillment(of: [finished],timeout: 5)
            await fulfillment(of: [late],timeout: 0.1)
            XCTAssertTrue(preview.image === first); XCTAssertFalse(preview.running)
            XCTAssertTrue(preview.message.isEmpty); XCTAssertTrue(issues.issues.isEmpty)
            withExtendedLifetime((image,errors)) {}
        }
    }

    func testCachedBlockChangesDoNotPublishBlankOrIdenticalImages() async throws {
        let fixture = CursorPreviewFixture(),preview = CursorPreview()
        let first = try await fixture.show(0,in: preview)
        var images: [CGImage?] = []
        let token = preview.$image.dropFirst().sink { images.append($0) }
        for x in 1..<16 {
            let image = try await fixture.show(x,in: preview)
            XCTAssertTrue(image === first)
        }
        XCTAssertTrue(images.isEmpty)
        preview.clear()
        XCTAssertEqual(images.count,1)
        XCTAssertNil(images[0])
        withExtendedLifetime(token) {}
    }

    func testPendingReplacementKeepsTheReadyImageAndFailureClearsIt() async throws {
        let started = expectation(description: "Replacement source requested"),gate = CursorPreviewReadGate()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-replacement")) { address in
            if address.x != 0 {
                started.fulfill()
                await gate.wait()
                throw WorldError.invalid("Replacement source unavailable")
            }
            return CursorPreviewFixture.source(address,state: CursorPreviewFixture.stone,objects: [])
        }
        let preview = CursorPreview(),materials = CursorPreviewFixture.materials()
        preview.update(CursorPreviewFixture.request(0),revision: 0,document: document,materials: materials)
        await preview.waitUntilIdle()
        let first = try XCTUnwrap(preview.image)
        preview.update(CursorPreviewFixture.request(32),revision: 0,document: document,materials: materials)
        await fulfillment(of: [started],timeout: 5)
        XCTAssertTrue(preview.running)
        XCTAssertTrue(preview.image === first)
        await gate.release()
        await preview.waitUntilIdle()
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
    }

    func testOneHundredEqualBlocksShareAnImageAcrossCoordinatesAndUnrelatedEdits() async throws {
        let fixture = CursorPreviewFixture(),preview = CursorPreview()
        let first = try await fixture.show(0,in: preview)
        for x in 1..<100 {
            let image = try await fixture.show(x,in: preview)
            XCTAssertTrue(image === first)
        }
        let far = BlockPosition(x: 200,y: 1,z: 1)
        let change = try await fixture.document.fill(BlockSelection(far,far),with: CursorPreviewFixture.dirt,id: UUID())
        let unchanged = try await fixture.show(0,in: preview,revision: change.revision)
        XCTAssertTrue(unchanged === first)
        preview.reset()
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
    }

    func testChangingMaterialsAtTheSameTargetReplacesTheImage() async throws {
        let fixture = CursorPreviewFixture(),preview = CursorPreview()
        let first = try await fixture.show(0,in: preview)
        let blue = CursorPreviewFixture.materials(red: false)
        let changed = try await fixture.show(0,in: preview,materials: blue)
        XCTAssertFalse(changed === first)
        XCTAssertNotEqual(try XCTUnwrap(first.dataProvider?.data) as Data,try XCTUnwrap(changed.dataProvider?.data) as Data)
        let restored = try await fixture.show(0,in: preview)
        XCTAssertTrue(restored === first)
    }

    func testBlockEntityMetadataIsNotSharedBetweenTargetsOrRevisions() async throws {
        let fields = [NBT.byte(3),.int(3),.float(Float(bitPattern: 0x7fc00001))]
        let objects = fields.enumerated().map { x,value in
            BlockEntity(position: BlockPosition(x: x,y: 1,z: 1),data: .compound([
                "id":.string("example:container"),"x":.int(Int32(x)),"y":.int(1),"z":.int(1),"Custom":value]))
        }
        let fixture = CursorPreviewFixture(objects: objects),preview = CursorPreview()
        let first = try await fixture.show(0,in: preview)
        let second = try await fixture.show(1,in: preview)
        let third = try await fixture.show(2,in: preview)
        XCTAssertFalse(first === second)
        XCTAssertFalse(first === third)
        let repeated = try await fixture.show(0,in: preview)
        let changed = try await fixture.show(0,in: preview,revision: 1)
        XCTAssertTrue(repeated === first)
        XCTAssertFalse(changed === first)
    }

    func testSwitchingDocumentsAtTheSameCoordinateReadsTheNewTarget() async throws {
        let first = CursorPreviewFixture(),next = CursorPreviewFixture(state: CursorPreviewFixture.dirt)
        let preview = CursorPreview()
        let stone = try await first.show(0,in: preview)
        let dirt = try await next.show(0,in: preview)
        XCTAssertFalse(stone === dirt)
        XCTAssertNotEqual(try XCTUnwrap(stone.dataProvider?.data) as Data,try XCTUnwrap(dirt.dataProvider?.data) as Data)
    }

    func testClearingAPendingTargetRejectsItsLateRead() async throws {
        let started = expectation(description: "Cursor source requested"),finished = expectation(description: "Cursor source released")
        let gate = CursorPreviewReadGate()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-late")) { address in
            started.fulfill()
            await gate.wait()
            finished.fulfill()
            return CursorPreviewFixture.source(address,state: CursorPreviewFixture.stone,objects: [])
        }
        let preview = CursorPreview(),point = BlockPosition(x: 0,y: 1,z: 1)
        preview.update(CursorPreviewFixture.request(point.x),revision: 0,document: document,materials: CursorPreviewFixture.materials())
        await fulfillment(of: [started],timeout: 5)
        preview.clear()
        let late = expectation(description: "Cleared cursor must not publish"),token = preview.$image.sink { image in
            if image != nil { late.fulfill() }
        }
        late.isInverted = true
        await gate.release()
        await fulfillment(of: [finished],timeout: 5)
        await fulfillment(of: [late],timeout: 0.1)
        XCTAssertNil(preview.image)
        XCTAssertFalse(preview.running)
        withExtendedLifetime(token) {}
    }
}

@MainActor struct CursorPreviewFixture {
    nonisolated static let stone = BlockState(name: "minecraft:stone",properties: [:])
    nonisolated static let dirt = BlockState(name: "minecraft:dirt",properties: [:])
    let document: WorldDocument
    let resources: MaterialLibrary

    init(state: BlockState = stone,objects: [BlockEntity] = []) {
        resources = Self.materials()
        document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-"+UUID().uuidString)) { address in
            Self.source(address,state: state,objects: objects)
        }
    }

    nonisolated static func source(_ address: ColumnAddress,state: BlockState,objects: [BlockEntity]) -> DocumentSource {
        let page = SectionPage(y: 0,palette: [state],indices: [UInt16](repeating: 0,count: 4096))
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0,
            blockEntities: objects.filter { $0.position.column == address })
        return DocumentSource(column: column,digest: Data("cursor-source:\(address.x),\(address.z)".utf8))
    }

    static func materials(red: Bool = true) -> MaterialLibrary {
        let a: [UInt8] = red ? [220,40,30,255] : [30,40,220,255]
        return MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: (0..<256).flatMap { _ in a }),
            TexturePixels(name: "dirt",rgba: (0..<256).flatMap { _ in [UInt8(30),210,40,255] })],layers: ["stone":0,"dirt":1])
    }

    static func request(_ x: Int) -> SelectionRequest {
        let point = BlockPosition(x: x,y: 1,z: 1)
        return SelectionRequest(selection: BlockSelection(point,point))
    }

    func show(_ x: Int,in preview: CursorPreview,revision: UInt64 = 0,materials: MaterialLibrary? = nil) async throws -> CGImage {
        preview.update(Self.request(x),revision: revision,document: document,materials: materials ?? resources)
        await preview.waitUntilIdle()
        return try XCTUnwrap(preview.image)
    }
}

private actor CursorPreviewReadGate {
    private var waiter: CheckedContinuation<Void,Never>?
    private var released = false
    func wait() async {
        if !released { await withCheckedContinuation { waiter = $0 } }
    }
    func release() { released = true; waiter?.resume(); waiter = nil }
}
