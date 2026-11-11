import Concurrency
import DataEditing
import Document
import Formats
import Foundation
import Synchronization
import WorldModel
import XCTest

@MainActor final class IndividualPreparationTests: XCTestCase {
    func testPreviewAndPlaceShareOneColdDecodeAndDoNotDecodeAReadyRoot() async throws {
        for bytes in [0, 64 << 10, 1 << 20] {
            for warm in [false, true] {
                for changed in [false, true] {
                    let decodes = Mutex(0)
                    let roots = NBTRootSession { text, check in
                        decodes.withLock { $0 += 1 }
                        return try SNBT.decode(text, check: check)
                    }
                    var template = try fixture(bytes: bytes)
                    let original = template.baseline
                    if warm { _ = try await roots.read(template.text, worker: .inventory) }
                    let loadedDecodes = decodes.withLock { $0 }
                    var input = IndividualCountInput(3)
                    if changed { input.edit(9) }
                    var encodes = 0
                    var clips = 0
                    for _ in 0..<2 {
                        let root = try await roots.read(template.text, worker: .inventory)
                        let prepared = try input.preparing(template, root: root) {
                            encodes += 1
                            return try SNBT.encode($0)
                        }
                        let clipboard = try prepared.value.clipboard(root: prepared.root)
                        clips += 1
                        XCTAssertEqual(clipboard.entities?.first?["Foreign"], original?["Foreign"])
                        XCTAssertEqual(clipboard.entities?.first?["ForeignEmpty"], .list(type: 12, []))
                        XCTAssertEqual(IndividualCountInput.amount(in: clipboard.entities?.first), changed ? 9 : 3)
                        input.accept(try XCTUnwrap(IndividualCountInput.amount(in: prepared.root)))
                        if !prepared.value.text.utf8.elementsEqual(template.text.utf8) {
                            roots.remember(try XCTUnwrap(prepared.root), text: prepared.value.text, replacing: template.text)
                        }
                        template = prepared.value
                    }
                    XCTAssertEqual(decodes.withLock { $0 } - loadedDecodes, warm ? 0 : 1)
                    XCTAssertEqual(encodes, changed ? 1 : 0)
                    XCTAssertEqual(clips, 2)
                    XCTAssertEqual(template.baseline, original)
                }
            }
        }
    }

    func testBothStackKeysAndCountKeysKeepEveryIntegerTypeAcrossVersions() throws {
        for version in [3700, 3955] {
            for stackKey in ["Item", "item"] {
                for countKey in ["Count", "count"] {
                    for tag in [NBT.byte(3), .short(3), .int(3), .long(3)] {
                        var root = try XCTUnwrap(try fixture(bytes: 0, version: version).baseline)
                        let stack = try XCTUnwrap(root["Item"])
                        guard case .compound(var fields) = root, case .compound(var item) = stack else { return XCTFail("Item root") }
                        fields["Item"] = nil
                        item["count"] = nil
                        item["Count"] = nil
                        item[countKey] = tag
                        fields[stackKey] = .compound(item)
                        root = .compound(fields)
                        let template = IndividualTemplate(kind: .item, state: .air, text: try SNBT.encode(root), dataVersion: version, baseline: root)
                        var input = IndividualCountInput(3)
                        input.edit(9)
                        let prepared = try input.preparing(template, root: root)
                        let clipboard = try prepared.value.clipboard(root: prepared.root)
                        let saved = clipboard.entities?.first?[stackKey]
                        XCTAssertEqual(saved?[countKey], try tag.replacingInteger(9))
                        XCTAssertEqual(saved?[countKey]?.tag, tag.tag)
                        XCTAssertEqual(clipboard.entities?.first?["ForeignEmpty"], .list(type: 12, []))
                    }
                }
            }
        }
    }

    func testAnUnchangedNumericCountKeepsExactRawTextWithoutEncoding() throws {
        var template = try fixture(bytes: 0)
        template.text = " \n" + template.text + "\n "
        let text = template.text
        var input = IndividualCountInput(3)
        input.edit("003")
        let prepared = try input.preparing(template, root: try SNBT.decode(text)) { _ in
            XCTFail("Unchanged count must not serialize Raw NBT")
            return ""
        }
        XCTAssertTrue(prepared.value.text.utf8.elementsEqual(text.utf8))
        XCTAssertEqual(IndividualCountInput.amount(in: prepared.root), 3)
        XCTAssertEqual(try prepared.value.clipboard(root: prepared.root).entities?.first?["ForeignEmpty"], .list(type: 12, []))
    }

    func testConflictingRawCountAndInvalidInputKeepBothSources() throws {
        let template = try fixture(bytes: 0)
        let root = try XCTUnwrap(template.baseline)
        var input = IndividualCountInput(3)
        input.edit(9)
        guard case .compound(var fields) = root, case .compound(var stack)? = fields["Item"] else { return XCTFail("Item root") }
        stack["count"] = .int(10)
        fields["Item"] = .compound(stack)
        let conflict = NBT.compound(fields)
        XCTAssertThrowsError(try input.preparing(template, root: conflict)) { XCTAssertTrue($0.localizedDescription.contains("also changed in NBT")) }
        XCTAssertEqual(input.text, "9")
        XCTAssertEqual(IndividualCountInput.amount(in: conflict), 10)
        for text in ["", "abc", "0", "100", "1.5", "999999999999999999999999999"] {
            input.edit(text)
            XCTAssertThrowsError(try input.preparing(template, root: root))
            XCTAssertEqual(input.text, text)
        }
        XCTAssertEqual(template.baseline, root)
    }

    func testTypedClipboardStillValidatesCountVersionAndCoordinates() throws {
        for version in [3700, 3955] {
            let template = try fixture(bytes: 0, version: version)
            guard case .compound(let root)? = template.baseline, case .compound(let item)? = root["Item"] else { return XCTFail("Item root") }
            var invalidCount = root
            var stack = item
            stack[item["Count"] != nil ? "Count" : "count"] = .int(Int32(ItemStackSchema(dataVersion: version).maximumCount + 1))
            invalidCount["Item"] = .compound(stack)
            XCTAssertThrowsError(try template.clipboard(root: .compound(invalidCount)))
            var invalidPosition = root
            invalidPosition["Pos"] = .list(type: 8, [.string("invalid"), .string("0"), .string("0")])
            XCTAssertThrowsError(try template.clipboard(root: .compound(invalidPosition)))
        }
    }

    private func fixture(bytes: Int, version: Int = 3955) throws -> IndividualTemplate {
        var template = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: version)
        guard case .compound(var root) = try SNBT.decode(template.text), case .compound(var item)? = root["Item"] else {
            throw WorldError.invalid("Item fixture is missing its stack")
        }
        try ItemStackSchema(dataVersion: version).updateCount(3, in: &item)
        root["Item"] = .compound(item)
        root["Foreign"] = .list(type: 8, [NBT](repeating: .string(String(repeating: "x", count: 1024)), count: bytes / 1024))
        root["ForeignEmpty"] = .list(type: 12, [])
        root["ForeignLong"] = .long(9_007_199_254_740_993)
        template.text = try SNBT.encode(.compound(root))
        template.baseline = .compound(root)
        return template
    }
}
