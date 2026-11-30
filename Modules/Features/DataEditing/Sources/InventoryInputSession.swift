import Concurrency
import Document
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class InventoryInputSession {
    package let roots: NBTRootSession
    package init(roots: NBTRootSession = NBTRootSession()) { self.roots = roots }
    package struct Target: Hashable, Sendable {
        package let key: String
        package let path: [NBTPath.Component]
        package let dataVersion: Int
        package let gameVersion: Int
        package let equipment: Bool
        package var name: String { NBTOutline.row(.compound([:]), path: equipment ? path : path + [.key(key)]).pathText + (equipment ? " · Equipment" : "") }
        package init(key: String, path: [NBTPath.Component], dataVersion: Int, equipment: Bool = false, gameVersion: Int? = nil) {
            self.key = key
            self.path = path
            self.dataVersion = dataVersion
            self.gameVersion = gameVersion ?? dataVersion
            self.equipment = equipment
        }
    }
    package static let worker = WorkPool.inventory
    package var changed: (@MainActor () -> Void)?
    private var editors: [Target: InventorySlotSession] = [:]
    package var hasChanges: Bool { editors.values.contains(where: \.hasChanges) }
    package var hasAcceptedChanges: Bool { editors.values.contains(where: \.hasPendingUpdate) }
    package var snapshot: [Target: InventorySlotSession.Snapshot] {
        editors.filter { $0.value.hasChanges }.mapValues(\.snapshot)
    }
    package var inputBusy: Bool { editors.values.contains(where: \.busy) }
    package func waitForInput() async throws {
        for editor in editors.values { try await editor.waitForUpdate() }
    }
    package var hasNavigation: Bool { editors.values.contains { $0.selected != 0 || $0.input.allowCustomSlot } }
    package var historyState: [Target: InventorySlotSession.HistoryState] {
        editors.filter { $0.value.hasChanges || $0.value.selected != 0 || $0.value.input.allowCustomSlot }.mapValues(\.historyState)
    }
    var preparationState: [Target: InventorySlotSession.HistoryState] { editors.mapValues(\.historyState) }

    func acceptPrepared(_ values: [Target: InventorySlotSession.HistoryState]) {
        for (target, value) in values {
            editor(key: target.key, path: target.path, dataVersion: target.dataVersion, equipment: target.equipment, gameVersion: target.gameVersion)
                .restoreHistory(value)
        }
    }

    package func restoreHistory(_ values: [Target: InventorySlotSession.HistoryState]) {
        discard()
        for (target, value) in values {
            editor(key: target.key, path: target.path, dataVersion: target.dataVersion, equipment: target.equipment, gameVersion: target.gameVersion)
                .restoreHistory(value)
        }
    }

    package func editor(key: String, path: [NBTPath.Component], dataVersion: Int, equipment: Bool = false, gameVersion: Int? = nil) -> InventorySlotSession {
        let target = Target(key: key, path: path, dataVersion: dataVersion, equipment: equipment, gameVersion: gameVersion)
        if let editor = editors[target] { return editor }
        let editor = InventorySlotSession(worker: Self.worker, equipment: equipment, roots: roots)
        editor.changed = { [weak self] in self?.changed?() }
        editors[target] = editor
        return editor
    }

    package func restoreSelection(from source: InventoryInputSession) {
        for (target, previous) in source.editors {
            editor(key: target.key, path: target.path, dataVersion: target.dataVersion, equipment: target.equipment, gameVersion: target.gameVersion)
                .choose(previous.selected, entries: [:], allowCustomSlot: previous.input.allowCustomSlot)
        }
    }

    package func acceptAll(current: @escaping @MainActor () -> String, accept: @escaping @MainActor (String) -> Void) async throws {
        for target in editors.keys.sorted(by: { $0.name < $1.name }) {
            try Task.checkCancellation()
            do { try await editors[target]?.waitForUpdate() } catch is CancellationError { throw CancellationError() } catch {
                throw WorldError.invalid(target.name + " · " + error.localizedDescription)
            }
            try Task.checkCancellation()
        }
        var expected = current()
        for target in editors.keys.sorted(by: { $0.name < $1.name }) {
            guard let editor = editors[target], editor.hasInputChanges else { continue }
            try Task.checkCancellation()
            guard current().utf8.elementsEqual(expected.utf8) else { throw WorldError.invalid("The inventory source changed; review it and try again.") }
            editor.acceptInput(
                source: expected, key: target.key, path: target.path, dataVersion: target.dataVersion, gameVersion: target.gameVersion, acceptance: "",
                current: current,
                accept: { value in
                    guard current().utf8.elementsEqual(expected.utf8) else { return }
                    accept(value)
                    expected = value
                })
            await editor.waitUntilIdle()
            try Task.checkCancellation()
            guard current().utf8.elementsEqual(expected.utf8) else { throw WorldError.invalid("The inventory source changed; review it and try again.") }
            guard !editor.hasInputChanges else {
                throw WorldError.invalid(
                    target.name + " · " + (editor.message.isEmpty ? "New input is waiting; review this slot and try again." : editor.message))
            }
        }
        guard !hasChanges else { throw WorldError.invalid("New inventory input is waiting; review it and try again.") }
    }

    package func cancel() { for editor in editors.values { editor.cancel() } }
    package func discard() {
        cancel()
        editors = [:]
        changed?()
    }
}
