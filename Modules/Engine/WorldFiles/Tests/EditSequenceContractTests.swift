import Foundation
import XCTest

struct ContractCell: Hashable, Sendable, CustomStringConvertible {
    let x: Int
    let y: Int
    let z: Int
    var description: String { "(\(x),\(y),\(z))" }
}

struct ContractBox: Sendable {
    let origin: ContractCell
    let size: ContractCell
    var cells: [ContractCell] {
        (0..<size.y).flatMap { y in
            (0..<size.z).flatMap { z in
                (0..<size.x).map { x in
                    ContractCell(x: origin.x + x, y: origin.y + y, z: origin.z + z)
                }
            }
        }
    }
}

enum ContractAction: CustomStringConvertible {
    case fill(ContractBox, String)
    case replace(ContractBox, String, String)
    case paste(ContractBox, ContractCell)
    case move(ContractBox, ContractCell)
    case rotate(ContractBox, ContractCell)
    case undo, redo, save, reopen

    var description: String {
        switch self {
        case .fill(let box, let state): return "Fill \(box.origin) size \(box.size) with \(state)"
        case .replace(let box, let from, let to): return "Replace \(from) with \(to) in \(box.origin) size \(box.size)"
        case .paste(let box, let to): return "Paste \(box.origin) size \(box.size) at \(to)"
        case .move(let box, let to): return "Move \(box.origin) size \(box.size) to \(to)"
        case .rotate(let box, let to): return "Rotate Y+ \(box.origin) size \(box.size) to \(to)"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .save: return "Save"
        case .reopen: return "Reopen saved world"
        }
    }
}

struct ContractObservation {
    let cells: [ContractCell: String]
    let disk: [ContractCell: String]
    let canUndo: Bool
    let canRedo: Bool
    let dirty: Bool
}

private struct ReferenceEdits {
    var history: [[ContractCell: String]]
    var cursor = 0
    var saved: [ContractCell: String]
    var cells: [ContractCell: String] { history[cursor] }

    init(_ box: ContractBox) {
        saved = Dictionary(uniqueKeysWithValues: box.cells.map { ($0, "minecraft:air") })
        history = [saved]
    }

    mutating func apply(_ action: ContractAction) {
        var next = cells
        switch action {
        case .fill(let box, let state):
            for point in box.cells { next[point] = state }
        case .replace(let box, let from, let to):
            for point in box.cells where next[point] == from { next[point] = to }
        case .paste(let box, let to), .move(let box, let to), .rotate(let box, let to):
            if case .move = action { for point in box.cells { next[point] = "minecraft:air" } }
            for point in box.cells {
                let x = point.x - box.origin.x
                let y = point.y - box.origin.y
                let z = point.z - box.origin.z
                let target: ContractCell
                if case .rotate = action {
                    target = .init(x: to.x + box.size.z - 1 - z, y: to.y + y, z: to.z + x)
                } else {
                    target = .init(x: to.x + x, y: to.y + y, z: to.z + z)
                }
                next[target] = cells[point]
            }
        case .undo:
            cursor = max(0, cursor - 1)
            return
        case .redo:
            cursor = min(history.count - 1, cursor + 1)
            return
        case .save:
            saved = cells
            return
        case .reopen:
            history = [saved]
            cursor = 0
            return
        }
        if next != cells {
            history = Array(history.prefix(cursor + 1)) + [next]
            cursor += 1
        }
    }
}

final class EditSequenceContractTests: XCTestCase {
    private let domain = ContractBox(origin: .init(x: -4, y: -2, z: -4), size: .init(x: 8, y: 4, z: 8))
    private let states = ["minecraft:air", "minecraft:stone", "minecraft:glass", "minecraft:gold_block"]

    func testSequenceSeed17() async throws { try await run(seed: 17) }
    func testSequenceSeed3955() async throws { try await run(seed: 3955) }
    func testSequenceSeedA17E() async throws { try await run(seed: 0xA17E) }

    func testNoOpFillAndUnmatchedReplaceKeepRedoAndOnlyRealEditsReplaceItsBranch() async throws {
        let driver = try EditContractDriver(domain: domain)
        defer { driver.remove() }
        var model = ReferenceEdits(domain)
        let area = ContractBox(origin: .init(x: -2, y: -1, z: -2), size: .init(x: 4, y: 2, z: 4))
        let oldBranch = ContractBox(origin: .init(x: -1, y: 0, z: -1), size: .init(x: 1, y: 1, z: 1))
        let newBranch = ContractBox(origin: .init(x: 0, y: -1, z: 0), size: .init(x: 1, y: 1, z: 1))
        let sourceFiles = try driver.sourceFiles()
        let actions: [ContractAction] = [
            .fill(area, states[1]), .fill(oldBranch, states[3]), .undo,
            .fill(area, states[1]), .replace(domain, states[2], states[3]),
            .redo, .undo, .fill(newBranch, states[2]), .fill(newBranch, states[2]),
            .undo, .undo, .redo, .redo,
        ]
        for (step, action) in actions.enumerated() {
            let context = "step \(step): \(action)"
            let before = await driver.document.snapshot()
            let status = await driver.document.status()
            let history = await driver.document.history()
            try await driver.perform(action)
            model.apply(action)
            let actual = try await driver.observe()
            XCTAssertEqual(actual.cells, model.cells, context)
            XCTAssertEqual(actual.disk, model.saved, context)
            XCTAssertEqual(actual.canUndo, model.cursor > 0, context)
            XCTAssertEqual(actual.canRedo, model.cursor + 1 < model.history.count, context)
            XCTAssertEqual(actual.dirty, model.cells != model.saved, context)
            XCTAssertEqual(try driver.sourceFiles(), sourceFiles, context)
            let currentHistory = await driver.document.history()
            if [3, 4, 8].contains(step) {
                let current = await driver.document.snapshot()
                let currentStatus = await driver.document.status()
                XCTAssertEqual(current.stateDigest, before.stateDigest, context)
                XCTAssertEqual(current.revision, before.revision, context)
                XCTAssertEqual(currentHistory, history, context)
                XCTAssertEqual(currentStatus.editedPages, status.editedPages, context)
                XCTAssertEqual(currentStatus.isDirty, status.isDirty, context)
                XCTAssertEqual(currentStatus.canUndo, status.canUndo, context)
                XCTAssertEqual(currentStatus.canRedo, status.canRedo, context)
                XCTAssertEqual(currentStatus.busy, status.busy, context)
                XCTAssertEqual(currentStatus.saving, status.saving, context)
            }
            if step == 7 {
                XCTAssertEqual(currentHistory.entries.count, 2, context)
                XCTAssertEqual(currentHistory.cursor, 2, context)
                XCTAssertEqual(currentHistory.entries.first, history.entries.first, context)
                XCTAssertNotNil(currentHistory.entries.last?.commandID, context)
                XCTAssertNotNil(history.entries.last?.commandID, context)
                XCTAssertNotEqual(currentHistory.entries.last?.commandID, history.entries.last?.commandID, context)
            }
        }
    }

    func testCoordinateSeamsKeepEditHistoryAndSavedContentTranslationInvariant() async throws {
        var control: [ContractObservation] = []
        for (boundary, y) in [(0, 15), (-16, -1), (16, -1), (512, 15)] {
            let origin = ContractCell(x: boundary - 2, y: y, z: boundary - 2)
            let domain = ContractBox(origin: origin, size: .init(x: 8, y: 4, z: 8))
            let driver = try EditContractDriver(domain: domain)
            defer { driver.remove() }
            var model = ReferenceEdits(domain)
            func point(_ x: Int, _ y: Int, _ z: Int) -> ContractCell {
                .init(x: origin.x + x, y: origin.y + y, z: origin.z + z)
            }
            let source = ContractBox(origin: point(1, 0, 1), size: .init(x: 2, y: 2, z: 3))
            let actions: [ContractAction] = [
                .fill(source, states[1]),
                .fill(.init(origin: point(1, 1, 2), size: .init(x: 1, y: 1, z: 1)), states[3]),
                .replace(source, states[1], states[2]),
                .move(source, point(4, 1, 4)),
                .undo, .redo, .save, .undo, .save, .redo, .save, .reopen,
            ]
            for (step, action) in actions.enumerated() {
                let context = "boundary \(boundary), Y \(y), step \(step): \(action)"
                do { try await driver.perform(action) } catch {
                    XCTFail("\(context): \(error)")
                    return
                }
                model.apply(action)
                let actual = try await driver.observe()
                for (name, observed, expected) in [("memory", actual.cells, model.cells), ("disk", actual.disk, model.saved)] {
                    for cell in domain.cells where observed[cell] != expected[cell] {
                        XCTFail("\(context), \(name) cell \(cell): expected \(expected[cell] ?? "missing"), got \(observed[cell] ?? "missing")")
                        return
                    }
                }
                XCTAssertEqual(actual.canUndo, model.cursor > 0, context)
                XCTAssertEqual(actual.canRedo, model.cursor + 1 < model.history.count, context)
                XCTAssertEqual(actual.dirty, model.cells != model.saved, context)
                func relative(_ cells: [ContractCell: String]) -> [ContractCell: String] {
                    Dictionary(
                        uniqueKeysWithValues: cells.map { cell, state in
                            (ContractCell(x: cell.x - origin.x, y: cell.y - origin.y, z: cell.z - origin.z), state)
                        })
                }
                let normalized = ContractObservation(
                    cells: relative(actual.cells), disk: relative(actual.disk),
                    canUndo: actual.canUndo, canRedo: actual.canRedo, dirty: actual.dirty)
                if boundary == 0 {
                    control.append(normalized)
                } else {
                    let expected = control[step]
                    XCTAssertEqual(normalized.cells, expected.cells, context)
                    XCTAssertEqual(normalized.disk, expected.disk, context)
                    XCTAssertEqual(normalized.canUndo, expected.canUndo, context)
                    XCTAssertEqual(normalized.canRedo, expected.canRedo, context)
                    XCTAssertEqual(normalized.dirty, expected.dirty, context)
                }
            }
        }
    }

    func testTwentyAcceptedEditsUndoRedoAndReopenAcrossRegionAndSectionSeams() async throws {
        let domain = ContractBox(origin: .init(x: 510, y: 15, z: -2), size: .init(x: 8, y: 4, z: 8))
        let driver = try EditContractDriver(domain: domain)
        defer { driver.remove() }
        var model = ReferenceEdits(domain)
        let edits: [ContractAction] = (0..<20).map { index in
            .fill(.init(origin: .init(x: 510 + index % 8, y: 15 + index / 8, z: -1), size: .init(x: 1, y: 1, z: 1)), states[1 + index % 3])
        }
        let actions = edits + Array(repeating: ContractAction.undo, count: 20) + Array(repeating: .redo, count: 20) + [.save, .reopen]
        for (step, action) in actions.enumerated() {
            try await driver.perform(action)
            model.apply(action)
            let actual = try await driver.observe()
            let context = "Step \(step): \(action)"
            XCTAssertEqual(actual.cells, model.cells, context)
            XCTAssertEqual(actual.disk, model.saved, context)
            XCTAssertEqual(actual.canUndo, model.cursor > 0, context)
            XCTAssertEqual(actual.canRedo, model.cursor + 1 < model.history.count, context)
            XCTAssertEqual(actual.dirty, model.cells != model.saved, context)
            if step == 19 { XCTAssertEqual(model.cursor, 20) }
            if step == 39 { XCTAssertEqual(model.cursor, 0) }
        }
    }

    private func run(seed: UInt64) async throws {
        let driver = try EditContractDriver(domain: domain)
        defer { driver.remove() }
        var model = ReferenceEdits(domain)
        var random = seed
        func next(_ count: Int) -> Int {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((random >> 32) % UInt64(count))
        }
        func box() -> ContractBox {
            let size = ContractCell(x: next(3) + 1, y: next(2) + 1, z: next(3) + 1)
            return ContractBox(origin: .init(x: -4 + next(9 - size.x), y: -2 + next(5 - size.y), z: -4 + next(9 - size.z)), size: size)
        }
        func destination(_ size: ContractCell) -> ContractCell {
            .init(x: -4 + next(9 - size.x), y: -2 + next(5 - size.y), z: -4 + next(9 - size.z))
        }
        let source = ContractBox(origin: .init(x: -1, y: -1, z: -2), size: .init(x: 2, y: 2, z: 3))
        let prelude: [ContractAction] = [
            .fill(source, states[1]),
            .fill(.init(origin: .init(x: 0, y: 0, z: 0), size: .init(x: 1, y: 1, z: 1)), states[2]),
            .rotate(source, .init(x: -2, y: -1, z: 1)),
            .move(source, .init(x: 0, y: -1, z: -2)),
            .paste(source, .init(x: -4, y: -2, z: -4)),
            .replace(domain, states[1], states[3]), .save, .undo, .save, .redo, .reopen,
        ]
        for step in 0..<131 {
            let action: ContractAction
            if step < prelude.count {
                action = prelude[step]
            } else {
                let area = box()
                switch next(10) {
                case 0, 1: action = .fill(area, states[next(states.count)])
                case 2: action = .replace(area, states[next(states.count)], states[next(states.count)])
                case 3: action = .paste(area, destination(area.size))
                case 4: action = .move(area, destination(area.size))
                case 5: action = .rotate(area, destination(.init(x: area.size.z, y: area.size.y, z: area.size.x)))
                case 6: action = model.cursor > 0 ? .undo : .save
                case 7: action = model.cursor + 1 < model.history.count ? .redo : .save
                case 8: action = .save
                default: action = .reopen
                }
            }
            let context = "seed \(seed), step \(step): \(action)"
            do { try await driver.perform(action) } catch {
                XCTFail("\(context): \(error)")
                return
            }
            model.apply(action)
            let actual = try await driver.observe()
            for (name, observed, expected) in [("memory", actual.cells, model.cells), ("disk", actual.disk, model.saved)] {
                for point in domain.cells where observed[point] != expected[point] {
                    XCTFail("\(context), \(name) cell \(point): expected \(expected[point] ?? "missing"), got \(observed[point] ?? "missing")")
                    return
                }
            }
            XCTAssertEqual(actual.canUndo, model.cursor > 0, context)
            XCTAssertEqual(actual.canRedo, model.cursor + 1 < model.history.count, context)
            XCTAssertEqual(actual.dirty, model.cells != model.saved, context)
        }
    }
}
