import AppKit
import Concurrency
import DataEditing
import DataUI
import Document
import Formats
import PixelUI
import SwiftUI
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NBTTreeEditingTests: XCTestCase {
    func testCancelFieldControlAndScopeKeepNewerRawAvailableOffscreen() async throws {
        let values = TreeValues()
        let host = NSHostingView(rootView: TreeView(values: values))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        try values.choose("Health")
        try await wait(host) { self.textFields(host).contains { $0.isEditable && Double($0.stringValue) == 20 } }
        values.input.field?.draft = "7"
        let newer = values.text.replacingOccurrences(of: "Health:20f", with: "Health:9f")
        values.text = newer
        try await wait(host) { values.input.field?.feedback.contains("input is kept") == true }
        let cancel = try XCTUnwrap(hint(host, title: "Cancel field"))
        let frame = cancel.convert(cancel.bounds, to: host)
        XCTAssertEqual(frame.width, Appearance.controlHeight, accuracy: 0.5)
        XCTAssertEqual(frame.height, Appearance.controlHeight, accuracy: 0.5)
        XCTAssertTrue(host.bounds.contains(frame))
        XCTAssertGreaterThan(cancel.visibleRect.height, 0)
        values.input.discard()
        try await wait(host) { values.input.field == nil }
        XCTAssertEqual(values.text, newer)
        XCTAssertEqual(try SNBT.decode(values.text)["Health"], .float(9))
        XCTAssertEqual(try SNBT.decode(values.text)["mod:keep"], .long(42))
        try values.choose("Air")
        XCTAssertEqual(values.input.field?.row.path, [.key("Air")])
        XCTAssertFalse(values.input.hasChanges)
        XCTAssertNil(host.window)
    }

    func testRemountingFieldsKeepsTypedInputSelectionSearchAndExpansion() async throws {
        let values = TreeValues()
        values.text = "{branch:{value:42L},other:7b}"
        let host = NSHostingView(rootView: AnyView(TreeView(values: values)))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        try await wait(host) { self.outline(host)?.numberOfRows == 2 }
        let outline = try XCTUnwrap(outline(host))
        outline.expandItem(outline.item(atRow: 0))
        outline.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        try await wait(host) { values.input.field?.row.path == [.key("branch"), .key("value")] }
        values.input.field?.draft = "9007199254740993"
        let id = values.input.field?.id
        let fields = values.input.fieldSession(worker: values.worker)
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        host.rootView = AnyView(TreeView(values: values))
        try await wait(host) { self.outline(host)?.numberOfRows == 3 }
        XCTAssertEqual(values.input.field?.id, id)
        XCTAssertEqual(values.input.field?.draft, "9007199254740993")
        XCTAssertEqual(values.input.field?.row.path, [.key("branch"), .key("value")])
        XCTAssertTrue(values.input.expanded.contains([.key("branch")]))
        XCTAssertTrue(fields === values.input.fieldSession(worker: values.worker))
        values.input.search = "value"
        try await wait(host) { self.outline(host)?.numberOfRows == 1 }
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        host.rootView = AnyView(TreeView(values: values))
        try await wait(host) { self.outline(host)?.numberOfRows == 1 }
        XCTAssertEqual(values.input.search, "value")
        XCTAssertEqual(values.input.field?.id, id)
        XCTAssertEqual(values.text, "{branch:{value:42L},other:7b}")
        values.input.search = "other"
        try await wait(host) { self.outline(host)?.numberOfRows == 1 && self.outline(host)?.selectedRow == -1 }
        XCTAssertEqual(values.input.field?.id, id)
        XCTAssertEqual(values.input.field?.draft, "9007199254740993")
    }

    func testPendingFieldSurvivesAnotherTargetAndApplyCreatesOneSavedUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        let draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        let row = NBTOutline.row(.long(99), path: [.key("CustomChest")])
        draft.tree.choose(row, value: .long(99), source: draft.text)
        draft.tree.field?.draft = "9007199254740993"
        XCTAssertTrue(editing.hasUnsavedChanges)
        editing.choose(.zero, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        editing.choose(point, extending: false)
        editing.inspectBlock(reload: false)
        await editing.waitForAction()
        XCTAssertTrue(editing.objectModel.dataInput.current(.block(point))?.tree === draft.tree)
        XCTAssertEqual(draft.tree.field?.draft, "9007199254740993")
        try await editing.acceptObjectData(entities: false)
        XCTAssertFalse(draft.tree.hasChanges)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        try await editing.saveAccepted()
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"], .long(9_007_199_254_740_993))
        editing.undo()
        await editing.waitForAction()
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.blockEntities.first { $0.position == point }?.data["CustomChest"], .long(99))
        await session.shutdown()
    }

    func testSelectingTheRootSectionKeepsItsChildrenAvailable() async throws {
        let values = TreeValues()
        let root = try SNBT.decode(values.text)
        values.input.choose(NBTOutline.row(root, path: []), value: root, source: values.text)
        let host = NSHostingView(rootView: TreeView(values: values, paths: [[]]))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        try await wait(host) { self.outline(host)?.numberOfRows == 1 }
        let outline = try XCTUnwrap(outline(host))
        let item = try XCTUnwrap(outline.item(atRow: 0))
        XCTAssertTrue(outline.isExpandable(item))
        outline.expandItem(item)
        try await wait(host) { self.outline(host)?.numberOfRows == 5 }
        XCTAssertEqual(values.input.field?.row.path, [])
        XCTAssertEqual(try SNBT.decode(values.text), root)
    }

    func testNativeOutlineReachesEveryLargeBranchAndKeepsExpansionAfterTypedEdit() async throws {
        let values = TreeValues()
        let original: NBT = .compound([
            "ALarge": .list(type: 4, (0..<6001).map { .long(Int64($0)) }),
            "ZAfter": .long(9_007_199_254_740_993), "mod:keep": .byte(7),
        ])
        values.text = try SNBT.encode(original)
        let host = NSHostingView(rootView: TreeView(values: values))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        try await wait(host) { self.outline(host)?.numberOfRows == 3 }
        let outline = try XCTUnwrap(outline(host))
        let branch = try XCTUnwrap(outline.item(atRow: 0))
        outline.expandItem(branch)
        XCTAssertEqual(outline.numberOfRows, 6004)
        let last = try XCTUnwrap(outline.item(atRow: 6001))
        XCTAssertEqual(outline.dataSource?.outlineView?(outline, objectValueFor: outline.tableColumns[1], byItem: last) as? String, "6000L")
        outline.selectRowIndexes(IndexSet(integer: 6002), byExtendingSelection: false)
        try await wait(host) { values.input.field?.row.path == [.key("ZAfter")] }
        let fields = NBTFieldSession(worker: values.worker)
        await fields.refresh(values.text, search: "")
        XCTAssertTrue(fields.rows.isEmpty)
        XCTAssertEqual(fields.root?["ALarge"]?.items.count, 6001)
        values.input.field?.draft = "9007199254740994"
        let updated = try await values.input.replacing(XCTUnwrap(values.input.field), using: fields, player: false)
        values.text = try XCTUnwrap(updated)
        try await wait(host) { self.outline(host)?.numberOfRows == 6004 && values.input.field?.draft == "9007199254740994" }
        XCTAssertEqual(try SNBT.decode(values.text)["ZAfter"], .long(9_007_199_254_740_994))
        XCTAssertEqual(try SNBT.decode(values.text)["mod:keep"], .byte(7))
        outline.collapseItem(outline.item(atRow: 0))
        XCTAssertEqual(outline.numberOfRows, 3)
        outline.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertEqual(values.input.field?.row.path, [.key("ZAfter")])
    }

    func testChoosingAnotherRowClosesThePreviousInlineField() async throws {
        let values = TreeValues()
        let host = NSHostingView(rootView: TreeView(values: values))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        try values.choose("Health", inline: true)
        try await wait(host) { self.textFields(host).contains { $0.isEditable && Double($0.stringValue) == 20 } }
        try values.choose("Air")
        try await wait(host) { self.textFields(host).contains { $0.isEditable && $0.stringValue == "300" } }
        XCTAssertFalse(try XCTUnwrap(values.input.field).inline)
        XCTAssertEqual(values.input.field?.row.path, [.key("Air")])
        XCTAssertFalse(textFields(host).contains { $0.isEditable && Double($0.stringValue) == 20 })
        try values.choose("CustomName", inline: true)
        try await wait(host) { self.textFields(host).contains { $0.isEditable && $0.stringValue == "Original" } }
        XCTAssertEqual(values.input.field?.row.path, [.key("CustomName")])
        XCTAssertEqual(try SNBT.decode(values.text)["mod:keep"], .long(42))
    }

    func testChoosingAnotherRowKeepsThePendingValueInOneEditor() async throws {
        let values = TreeValues()
        let host = NSHostingView(rootView: TreeView(values: values))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        try values.choose("Health", inline: true)
        try await wait(host) { self.textFields(host).contains { $0.isEditable && Double($0.stringValue) == 20 } }
        values.input.field?.draft = "7"
        try values.choose("Air")
        try await wait(host) {
            self.textFields(host).contains { $0.isEditable && $0.stringValue == "7" }
                && self.outline(host).map { !self.textFields($0).contains(where: \.isEditable) } == true
        }
        XCTAssertEqual(values.input.field?.row.path, [.key("Health")])
        XCTAssertEqual(values.input.field?.draft, "7")
        XCTAssertTrue(values.input.hasChanges)
        XCTAssertTrue(values.input.field?.feedback.contains("Set or cancel") == true)
    }

    func testAcceptingTheVisibleFieldKeepsOtherValuesAndTypes() async throws {
        let values = TreeValues()
        let fields = NBTFieldSession(worker: values.worker)
        await fields.refresh(values.text, search: "")
        try values.choose("Health", inline: true)
        try values.choose("Air")
        try values.choose("Health", inline: true)
        values.input.field?.draft = "7"
        let updated = try await values.input.replacing(XCTUnwrap(values.input.field), using: fields, player: false)
        let root = try SNBT.decode(XCTUnwrap(updated))
        XCTAssertEqual(root["Health"], .float(7))
        XCTAssertEqual(root["Air"], .short(300))
        XCTAssertEqual(root["CustomName"], .string("Original"))
        XCTAssertEqual(root["mod:keep"], .long(42))
        XCTAssertFalse(try XCTUnwrap(values.input.field).inline)
        XCTAssertEqual(fields.root?["Health"], .float(20))
    }

    func testSearchRefreshPreservesInputAndRawChangesRequireExplicitDiscard() throws {
        let values = TreeValues()
        try values.choose("Health", inline: true)
        values.input.field?.draft = "7"
        let id = try XCTUnwrap(values.input.field?.id)
        values.input.refresh(try SNBT.decode(values.text), source: values.text)
        XCTAssertEqual(values.input.field?.id, id)
        XCTAssertEqual(values.input.field?.draft, "7")
        let changed = "{Health:9f,Air:300s}"
        values.input.refresh(try SNBT.decode(changed), source: changed)
        XCTAssertEqual(values.input.field?.id, id)
        XCTAssertEqual(values.input.field?.draft, "7")
        XCTAssertTrue(values.input.field?.feedback.contains("input is kept") == true)
        values.input.field?.draft = "20.0"
        values.input.refresh(try SNBT.decode(changed), source: changed)
        XCTAssertNotEqual(values.input.field?.id, id)
        XCTAssertEqual(values.input.field?.draft, "9.0")
        XCTAssertFalse(try XCTUnwrap(values.input.field).inline)
        values.input.refresh(try SNBT.decode("{Air:300s}"), source: "{Air:300s}")
        XCTAssertNil(values.input.field)
    }

    func testFieldApplyCreatesOneUndoAndSurvivesSaveReopenUndoRedo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("fields.schem")
        let entity = try SNBT.decode(#"{id:"minecraft:pig",UUID:[I;1,2,3,4],Pos:[0.5d,0.25d,0.5d],Health:20f,Air:300s,"mod:keep":42L}"#)
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: [], entities: [entity])
        try StructureFormat.write(clipboard, to: file)
        let source = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let text = try SNBT.encode(.compound(["Entities": .list(type: 10, [entity])]))
        let fields = NBTFieldSession(worker: WorkPool(name: "NBT field save", count: 1))
        let input = NBTTreeInput()
        await fields.refresh(text, search: "")
        for key in ["Health", "Air", "Health"] {
            let path: [NBTPath.Component] = [.key("Entities"), .index(0), .key(key)]
            let value = try XCTUnwrap(entity[key])
            input.choose(NBTOutline.row(value, path: path), value: value, source: text, inline: key == "Health")
        }
        input.field?.draft = "7"
        let updated = try await input.replacing(XCTUnwrap(input.field), using: fields, player: false)
        let proposal = try EntityNBTEdit(
            original: source.clipboard, request: SelectionRequest(selection: source.bounds),
            text: XCTUnwrap(updated), baseline: text, remove: false
        ).proposal
        let prepared = try await document.prepareEdit(proposal.validatedEdits(), label: proposal.label)
        let change = try await document.apply(prepared.edit, id: UUID())
        XCTAssertNotNil(change)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        for phase in 0..<3 {
            if phase == 1 { _ = try await document.undo(id: UUID()) }
            if phase == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            let reopened = try XCTUnwrap(StructureFormat.read(file).entities?.first)
            XCTAssertEqual(reopened["Health"], .float(phase == 1 ? 20 : 7))
            XCTAssertEqual(reopened["Air"], .short(300))
            XCTAssertEqual(reopened["mod:keep"], .long(42))
            XCTAssertEqual(reopened["UUID"], entity["UUID"])
        }
    }

    func testAnotherFieldNewerInputAndEscapeRejectAnInFlightReplacement() async throws {
        for change in 0..<4 {
            let values = TreeValues()
            let fields = NBTFieldSession(worker: values.worker)
            await fields.refresh(values.text, search: "")
            try values.choose("Health", inline: true)
            values.input.field?.draft = "7"
            let gate = DispatchSemaphore(value: 0)
            let started = expectation(description: "Worker blocked")
            let holding = Task {
                try await values.worker.run {
                    started.fulfill()
                    gate.wait()
                    return true
                }
            }
            await fulfillment(of: [started], timeout: 5)
            let captured = try XCTUnwrap(values.input.field)
            let replacement = Task { try await values.input.replacing(captured, using: fields, player: false) }
            for _ in 0..<200 where values.worker.outstanding < 2 { await Task.yield() }
            XCTAssertGreaterThan(values.worker.outstanding, 1)
            switch change {
            case 0: try values.choose("Air")
            case 1: try values.choose("Health", inline: true)
            case 2: values.input.field?.draft = "9"
            default: values.input.field = nil
            }
            gate.signal()
            _ = try await holding.value
            let updated = try await replacement.value
            XCTAssertNil(updated)
            XCTAssertEqual(fields.root?["Health"], .float(20))
            XCTAssertEqual(fields.source, values.text)
            if change == 2 { XCTAssertEqual(values.input.field?.draft, "9") }
        }
    }

    func testAcceptanceDoesNotConsumeInputTypedBeforeTheTaskStarts() async throws {
        let values = TreeValues()
        let fields = NBTFieldSession(worker: values.worker)
        await fields.refresh(values.text, search: "")
        try values.choose("Health", inline: true)
        values.input.field?.draft = "7"
        let captured = try XCTUnwrap(values.input.field)
        values.input.field?.draft = "9"
        let updated = try await values.input.replacing(captured, using: fields, player: false)
        XCTAssertNil(updated)
        XCTAssertEqual(values.input.field?.draft, "9")
        XCTAssertEqual(fields.root?["Health"], .float(20))
    }

    private func hint(_ view: NSView, title: String) -> HoverHintTarget? {
        if let target = view as? HoverHintTarget, target.accessibilityHelp()?.components(separatedBy: "\n").first == title { return target }
        return view.subviews.lazy.compactMap { self.hint($0, title: title) }.first
    }

    private func textFields(_ view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields)
    }

    private func outline(_ view: NSView) -> NSOutlineView? { (view as? NSOutlineView) ?? view.subviews.lazy.compactMap(outline).first }

    private func wait(_ host: NSView, file: StaticString = #filePath, line: UInt = #line, until ready: () -> Bool) async throws {
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The NBT tree did not reach the expected visible state: \(textFields(host).map(\.stringValue))", file: file, line: line)
    }
}

@MainActor private final class TreeValues: ObservableObject {
    @Published var text = #"{Health:20f,Air:300s,CustomName:"Original","mod:keep":42L}"#
    let worker = WorkPool(name: "NBT tree editing", count: 1)
    let input = NBTTreeInput()

    func choose(_ key: String, inline: Bool = false) throws {
        let value = try XCTUnwrap(SNBT.decode(text)[key])
        input.choose(NBTOutline.row(value, path: [.key(key)]), value: value, source: text, inline: inline)
    }
}

private struct TreeView: View {
    @ObservedObject var values: TreeValues
    let paths: [[NBTPath.Component]]?
    init(values: TreeValues, paths: [[NBTPath.Component]]? = nil) {
        self.values = values
        self.paths = paths
    }
    var body: some View {
        NBTTreePanel(text: $values.text, expanded: true, showsHeader: false, paths: paths, worker: values.worker, input: values.input)
            .font(Appearance.body).foregroundStyle(Appearance.ink)
    }
}
