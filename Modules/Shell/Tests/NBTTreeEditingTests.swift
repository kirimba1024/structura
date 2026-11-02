import DataEditing
import AppKit
import Concurrency
import DataUI
import Document
import Formats
import PixelUI
import SwiftUI
import WorldFiles
import WorldModel
import XCTest

@MainActor final class NBTTreeEditingTests: XCTestCase {
    func testChoosingAnotherRowClosesThePreviousInlineField() async throws {
        let values = TreeValues()
        let host = NSHostingView(rootView: TreeView(values: values))
        host.frame = NSRect(x: 0,y: 0,width: 600,height: 420)
        try values.choose("Health",inline: true)
        try await wait(host) { self.textFields(host).contains { $0.isEditable && Double($0.stringValue) == 20 } }
        try values.choose("Air")
        try await wait(host) { self.textFields(host).contains { $0.isEditable && $0.stringValue == "300" } }
        XCTAssertFalse(try XCTUnwrap(values.input.field).inline)
        XCTAssertEqual(values.input.field?.row.path,[.key("Air")])
        XCTAssertFalse(textFields(host).contains { $0.isEditable && Double($0.stringValue) == 20 })
        try values.choose("CustomName",inline: true)
        try await wait(host) { self.textFields(host).contains { $0.isEditable && $0.stringValue == "Original" } }
        XCTAssertEqual(values.input.field?.row.path,[.key("CustomName")])
        XCTAssertEqual(try SNBT.decode(values.text)["mod:keep"],.long(42))
    }

    func testAcceptingTheVisibleFieldKeepsOtherValuesAndTypes() async throws {
        let values = TreeValues(),fields = NBTFieldSession(worker: values.worker)
        await fields.refresh(values.text,expanded: [],search: "")
        try values.choose("Health",inline: true)
        try values.choose("Air")
        try values.choose("Health",inline: true)
        values.input.field?.draft = "7"
        let updated = try await values.input.replacing(XCTUnwrap(values.input.field),using: fields,player: false)
        let root = try SNBT.decode(XCTUnwrap(updated))
        XCTAssertEqual(root["Health"],.float(7))
        XCTAssertEqual(root["Air"],.short(300))
        XCTAssertEqual(root["CustomName"],.string("Original"))
        XCTAssertEqual(root["mod:keep"],.long(42))
        XCTAssertFalse(try XCTUnwrap(values.input.field).inline)
        XCTAssertEqual(fields.root?["Health"],.float(20))
    }

    func testSearchRefreshPreservesTheInputAndANewSourceReplacesIt() throws {
        let values = TreeValues()
        try values.choose("Health",inline: true)
        values.input.field?.draft = "7"
        let id = try XCTUnwrap(values.input.field?.id)
        values.input.refresh(try SNBT.decode(values.text),source: values.text)
        XCTAssertEqual(values.input.field?.id,id)
        XCTAssertEqual(values.input.field?.draft,"7")
        let changed = "{Health:9f,Air:300s}"
        values.input.refresh(try SNBT.decode(changed),source: changed)
        XCTAssertNotEqual(values.input.field?.id,id)
        XCTAssertEqual(values.input.field?.draft,"9.0")
        XCTAssertFalse(try XCTUnwrap(values.input.field).inline)
        values.input.refresh(try SNBT.decode("{Air:300s}"),source: "{Air:300s}")
        XCTAssertNil(values.input.field)
    }

    func testFieldApplyCreatesOneUndoAndSurvivesSaveReopenUndoRedo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("fields.schem")
        let entity = try SNBT.decode(#"{id:"minecraft:pig",UUID:[I;1,2,3,4],Pos:[0.5d,0.25d,0.5d],Health:20f,Air:300s,"mod:keep":42L}"#)
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [.air],indices: [0],objects: [],entities: [entity])
        try StructureFormat.write(clipboard,to: file)
        let source = try StructureSource(file: file),backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file,bounds: source.bounds,persistence: backing) { try backing.source($0) }
        let text = try SNBT.encode(.compound(["Entities":.list(type: 10,[entity])]))
        let fields = NBTFieldSession(worker: WorkPool(name: "NBT field save",count: 1)),input = NBTTreeInput()
        await fields.refresh(text,expanded: [],search: "")
        for key in ["Health","Air","Health"] {
            let path: [NBTPath.Component] = [.key("Entities"),.index(0),.key(key)]
            let value = try XCTUnwrap(entity[key])
            input.choose(NBTOutline.row(value,path: path),value: value,source: text,inline: key == "Health")
        }
        input.field?.draft = "7"
        let updated = try await input.replacing(XCTUnwrap(input.field),using: fields,player: false)
        let proposal = try EntityNBTEdit(original: source.clipboard,request: SelectionRequest(selection: source.bounds),
            text: XCTUnwrap(updated),baseline: text,remove: false).proposal
        let prepared = try await document.prepareEdit(proposal.validatedEdits(),label: proposal.label)
        let change = try await document.apply(prepared.edit,id: UUID())
        XCTAssertNotNil(change)
        let history = await document.history()
        XCTAssertEqual(history.entries.count,1)
        for phase in 0..<3 {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let reopened = try XCTUnwrap(StructureFormat.read(file).entities?.first)
            XCTAssertEqual(reopened["Health"],.float(phase == 1 ? 20 : 7))
            XCTAssertEqual(reopened["Air"],.short(300))
            XCTAssertEqual(reopened["mod:keep"],.long(42))
            XCTAssertEqual(reopened["UUID"],entity["UUID"])
        }
    }

    func testAnotherFieldNewerInputAndEscapeRejectAnInFlightReplacement() async throws {
        for change in 0..<4 {
            let values = TreeValues(),fields = NBTFieldSession(worker: values.worker)
            await fields.refresh(values.text,expanded: [],search: "")
            try values.choose("Health",inline: true)
            values.input.field?.draft = "7"
            let gate = DispatchSemaphore(value: 0),started = expectation(description: "Worker blocked")
            let holding = Task { try await values.worker.run { started.fulfill(); gate.wait(); return true } }
            await fulfillment(of: [started],timeout: 5)
            let captured = try XCTUnwrap(values.input.field)
            let replacement = Task { try await values.input.replacing(captured,using: fields,player: false) }
            for _ in 0..<200 where values.worker.outstanding < 2 { await Task.yield() }
            XCTAssertGreaterThan(values.worker.outstanding,1)
            switch change {
            case 0: try values.choose("Air")
            case 1: try values.choose("Health",inline: true)
            case 2: values.input.field?.draft = "9"
            default: values.input.field = nil
            }
            gate.signal(); _ = try await holding.value
            let updated = try await replacement.value
            XCTAssertNil(updated)
            XCTAssertEqual(fields.root?["Health"],.float(20))
            XCTAssertEqual(fields.source,values.text)
            if change == 2 { XCTAssertEqual(values.input.field?.draft,"9") }
        }
    }

    func testAcceptanceDoesNotConsumeInputTypedBeforeTheTaskStarts() async throws {
        let values = TreeValues(),fields = NBTFieldSession(worker: values.worker)
        await fields.refresh(values.text,expanded: [],search: "")
        try values.choose("Health",inline: true)
        values.input.field?.draft = "7"
        let captured = try XCTUnwrap(values.input.field)
        values.input.field?.draft = "9"
        let updated = try await values.input.replacing(captured,using: fields,player: false)
        XCTAssertNil(updated)
        XCTAssertEqual(values.input.field?.draft,"9")
        XCTAssertEqual(fields.root?["Health"],.float(20))
    }

    private func textFields(_ view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields)
    }

    private func wait(_ host: NSView,file: StaticString = #filePath,line: UInt = #line,until ready: () -> Bool) async throws {
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The NBT tree did not reach the expected visible state: \(textFields(host).map(\.stringValue))",file: file,line: line)
    }
}

@MainActor private final class TreeValues: ObservableObject {
    @Published var text = #"{Health:20f,Air:300s,CustomName:"Original","mod:keep":42L}"#
    let worker = WorkPool(name: "NBT tree editing",count: 1)
    let input = NBTTreeInput()

    func choose(_ key: String,inline: Bool = false) throws {
        let value = try XCTUnwrap(SNBT.decode(text)[key])
        input.choose(NBTOutline.row(value,path: [.key(key)]),value: value,source: text,inline: inline)
    }
}

private struct TreeView: View {
    @ObservedObject var values: TreeValues
    var body: some View {
        NBTTreePanel(text: $values.text,expanded: true,showsHeader: false,worker: values.worker,input: values.input)
            .font(Appearance.body).foregroundStyle(Appearance.ink)
    }
}
