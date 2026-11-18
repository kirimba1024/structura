import Concurrency
import DataEditing
import Document
import Formats
import WorldModel
import XCTest

@MainActor final class NBTPropertiesInputTests: XCTestCase {
    func testMixedSharedInputAcceptsOnceAndPreservesLaterRawConflicts() async throws {
        let input = NBTPropertiesInputSession()
        var text = "{Entities:[{id:'minecraft:horse',Pos:[0d,0d,0d],Silent:1b,Foreign:9L},{id:'minecraft:horse',Pos:[1d,0d,0d],Silent:0s,Foreign:10L}]}"
        await input.refresh(text, entities: true, dataVersion: 3955, sharedEntities: true)
        let silent = try XCTUnwrap(input.fields.first { $0.path.last == .key("Silent") })
        XCTAssertEqual(input.text(for: silent), "")
        input.edit("1", property: silent)
        try await input.acceptAll(current: { text }, accept: { text = $0 })
        let root = try SNBT.decode(text)
        XCTAssertEqual(root["Entities"]?.items[0]["Silent"], .byte(1))
        XCTAssertEqual(root["Entities"]?.items[1]["Silent"], .short(1))
        XCTAssertEqual(root["Entities"]?.items[1]["Foreign"], .long(10))
        XCTAssertFalse(input.hasChanges)
        await input.refresh(text, entities: true, dataVersion: 3955, sharedEntities: true)
        let current = try XCTUnwrap(input.fields.first { $0.path.last == .key("Silent") })
        input.edit("0", property: current)
        text += " "
        do {
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("Later Raw input was overwritten")
        } catch {}
        XCTAssertTrue(text.hasSuffix(" "))
        XCTAssertTrue(input.hasChanges)
    }

    func testViewingDefaultPropertiesAndReturningAToggleToOffKeepTheDraftClean() async throws {
        let drafts = NBTDraftSession()
        let source = "{id:'minecraft:cow',Pos:[0d,0d,0d],Foreign:99L}"
        let draft = drafts.install(.block(.zero), revision: 0, text: source, reload: false)
        await draft.properties.refresh(draft.text, dataVersion: 3955)
        let flag = try XCTUnwrap(draft.properties.fields.first { $0.path == [.key("Invulnerable")] })
        XCTAssertFalse(drafts.isDirty)
        draft.properties.edit("1", property: flag)
        XCTAssertTrue(drafts.isDirty)
        await draft.properties.refresh(draft.text, dataVersion: 3955)
        XCTAssertEqual(draft.properties.text(for: flag), "1")
        draft.properties.edit("0", property: flag)
        XCTAssertFalse(drafts.isDirty)
        try await draft.properties.acceptAll(current: { drafts.blockText }, accept: { drafts.blockText = $0 })
        XCTAssertEqual(drafts.blockText, source)
        draft.properties.edit("1", property: flag)
        try await draft.properties.acceptAll(current: { drafts.blockText }, accept: { drafts.blockText = $0 })
        XCTAssertEqual(try SNBT.decode(drafts.blockText)["Invulnerable"], .byte(1))
        XCTAssertEqual(try SNBT.decode(drafts.blockText)["Foreign"], .long(99))
        XCTAssertTrue(drafts.isDirty)
        let input = NBTPropertiesInputSession()
        await input.refresh("{Silent:1f}", dataVersion: 3955)
        let silent = try XCTUnwrap(input.fields.first)
        input.edit("0", property: silent)
        XCTAssertTrue(input.hasChanges)
        input.edit("1", property: silent)
        XCTAssertFalse(input.hasChanges)
    }

    func testFocusedItemFieldsKeepTheirOwnerWhenReturningToObjectProperties() async throws {
        let input = NBTPropertiesInputSession()
        var text = "{id:'minecraft:chest',Items:[{Slot:0b,id:'minecraft:apple',count:3},{Slot:1b,id:'minecraft:stone',count:7}],Foreign:99L}"
        let original = try SNBT.decode(text)
        await input.refresh(text, dataVersion: 3955, focusPath: [.key("Items"), .index(0)])
        let name = try XCTUnwrap(input.fields.first { $0.title == "Item name" })
        input.edit("Lunch", property: name)
        await input.refresh(text, dataVersion: 3955)
        try await input.acceptAll(current: { text }, accept: { text = $0 })
        let saved = try SNBT.decode(text)
        XCTAssertEqual(NBTProperties.componentText(try XCTUnwrap(saved["Items"]?.items[0]["components"]?["minecraft:custom_name"]?.text)), "Lunch")
        XCTAssertEqual(saved["Items"]?.items[1], original["Items"]?.items[1])
        XCTAssertEqual(saved["Foreign"], original["Foreign"])
    }

    func testUnacceptedPropertiesAreDirtyAndAnOlderDiscardCannotEraseNewInput() async throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let draft = drafts.install(target, revision: 0, text: "{Health:20f,Foreign:99L}", reload: false)
        await draft.properties.refresh(draft.text, dataVersion: 3955)
        let health = try XCTUnwrap(draft.properties.fields.first)
        draft.properties.edit("5", property: health)
        XCTAssertTrue(drafts.isDirty)
        let old = try XCTUnwrap(drafts.capture(target))
        draft.properties.edit("7", property: health)
        XCTAssertFalse(drafts.discard(old))
        try await draft.properties.acceptAll(current: { drafts.blockText }, accept: { drafts.blockText = $0 })
        XCTAssertEqual(try SNBT.decode(drafts.blockText)["Health"], .float(7))
        XCTAssertEqual(try SNBT.decode(drafts.blockText)["Foreign"], .long(99))
        XCTAssertTrue(drafts.isDirty)
        XCTAssertFalse(draft.properties.hasChanges)
    }

    func testInvalidAndConflictingFieldsKeepTheirInputAndDoNotReplaceRawEdits() async throws {
        let input = NBTPropertiesInputSession()
        var text = "{Health:20f,Foreign:99L}"
        await input.refresh(text, dataVersion: 3955)
        let health = try XCTUnwrap(input.fields.first)
        input.edit("wrong", property: health)
        do {
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("Invalid field accepted")
        } catch {}
        XCTAssertEqual(input.text(for: health), "wrong")
        XCTAssertTrue(input.hasChanges)
        input.edit("7", property: health)
        text = "{Health:19f,Foreign:101L}"
        do {
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("New Raw edit overwritten")
        } catch {}
        XCTAssertEqual(text, "{Health:19f,Foreign:101L}")
        XCTAssertEqual(input.text(for: health), "7")
    }

    func testNewInputDuringPreparationIsPreservedForTheNextAcceptance() async throws {
        let worker = WorkPool(name: "Properties test", count: 1)
        let input = NBTPropertiesInputSession(worker: worker)
        var text = "{Health:20f}"
        await input.refresh(text, dataVersion: 3955)
        let health = try XCTUnwrap(input.fields.first)
        input.edit("5", property: health)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Worker held")
        defer { gate.signal() }
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let accepting = Task { try await input.acceptAll(current: { text }, accept: { text = $0 }) }
        for _ in 0..<100 where !input.busy { await Task.yield() }
        XCTAssertTrue(input.busy)
        input.edit("9", property: health)
        gate.signal()
        try await holding.value
        do {
            try await accepting.value
            XCTFail("Older input accepted")
        } catch {}
        XCTAssertEqual(text, "{Health:20f}")
        XCTAssertEqual(input.text(for: health), "9")
        try await input.acceptAll(current: { text }, accept: { text = $0 })
        XCTAssertEqual(try SNBT.decode(text)["Health"], .float(9))
    }
}
