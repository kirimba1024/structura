import Concurrency
import Document
import Formats
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class InventorySlotSession {
    package struct Input: Equatable, Sendable {
        package let slot: Int
        package let item: String
        package let count: String
        package let revision: UInt64
        package let fromCatalog: Bool
        package let allowCustomSlot: Bool
        package init(slot: Int, item: String, count: String, revision: UInt64, fromCatalog: Bool = false, allowCustomSlot: Bool = false) {
            self.slot = slot
            self.item = item
            self.count = count
            self.revision = revision
            self.fromCatalog = fromCatalog
            self.allowCustomSlot = allowCustomSlot
        }
    }
    package struct Snapshot: Equatable, Sendable {
        package let input: Input
        package let update: UUID?
    }
    @MainActor private final class Update {
        let id = UUID()
        private var result: Result<Void, Error>?
        private var waiters: [CheckedContinuation<Void, Error>] = []

        func wait() async throws {
            if let result { return try result.get() }
            try await withCheckedThrowingContinuation { waiters.append($0) }
        }

        func finish(_ result: Result<Void, Error>) {
            guard self.result == nil else { return }
            self.result = result
            let pending = waiters
            waiters = []
            for waiter in pending { waiter.resume(with: result) }
        }
    }
    package private(set) var selected = 0
    package var item = "" {
        didSet {
            if !receiving, item != oldValue {
                catalogChoice = false
                revision &+= 1
                message = ""
                changed?()
            }
        }
    }
    package var countText = "1" {
        didSet {
            if !receiving, countText != oldValue {
                revision &+= 1
                message = ""
                changed?()
            }
        }
    }
    package private(set) var revision: UInt64 = 0
    package var changed: (@MainActor () -> Void)?
    package var input: Input {
        Input(slot: selected, item: item, count: countText, revision: revision, fromCatalog: catalogChoice, allowCustomSlot: customSlotChoice)
    }
    package var count: Int {
        get { Int(countText) ?? loadedCount }
        set { countText = String(newValue) }
    }
    package private(set) var busy = false
    package private(set) var message = ""
    private var loadedItem = ""
    private var loadedCount = 1
    private var loadedOwner: InventoryOwner?
    private var receiving = false
    private var catalogChoice = false
    private var customSlotChoice = false
    private var pendingUpdate: Update?
    private let work = LatestTask()
    private let worker: WorkPool
    private let roots: NBTRootSession
    private let equipment: Bool

    package init(worker: WorkPool, equipment: Bool = false, roots: NBTRootSession = NBTRootSession()) {
        self.roots = roots
        self.worker = worker
        self.equipment = equipment
    }
    package var hasInputChanges: Bool { item != loadedItem || countText != String(loadedCount) }
    package var hasChanges: Bool { hasInputChanges || pendingUpdate != nil }
    package var hasPendingUpdate: Bool { pendingUpdate != nil }
    package var snapshot: Snapshot { Snapshot(input: input, update: pendingUpdate?.id) }
    package struct HistoryState: Equatable, Sendable {
        let selected: Int
        let item: String
        let count: String
        let loadedItem: String
        let loadedCount: Int
        let owner: InventoryOwner?
        let fromCatalog: Bool
        let allowCustomSlot: Bool
    }
    package var historyState: HistoryState {
        HistoryState(
            selected: selected, item: item, count: countText, loadedItem: loadedItem, loadedCount: loadedCount, owner: loadedOwner, fromCatalog: catalogChoice,
            allowCustomSlot: customSlotChoice)
    }
    package func restoreHistory(_ value: HistoryState) {
        cancel()
        receiving = true
        selected = value.selected
        item = value.item
        countText = value.count
        loadedItem = value.loadedItem
        loadedCount = value.loadedCount
        loadedOwner = value.owner
        catalogChoice = value.fromCatalog
        customSlotChoice = value.allowCustomSlot
        receiving = false
        revision &+= 1
        changed?()
    }
    package func waitForUpdate() async throws { try await pendingUpdate?.wait() }

    package func chooseCatalogItem(_ identifier: String) {
        guard item != identifier || !catalogChoice && item != loadedItem else { return }
        receiving = true
        item = identifier
        catalogChoice = true
        receiving = false
        revision &+= 1
        message = ""
        changed?()
    }

    package func select(
        _ slot: Int?, entries: [Int: NBT], source: String, key: String, path: [NBTPath.Component], dataVersion: Int, gameVersion: Int? = nil,
        acceptance: String, allowCustomSlot: Bool = false,
        current: @escaping @MainActor () -> String, accept: @escaping @MainActor (String) -> Void
    ) {
        guard !busy else { return }
        guard let slot, (-128...127).contains(slot) else {
            message = "Enter a whole number for Slot (−128…127). Your input is kept."
            return
        }
        guard slot != selected else {
            if allowCustomSlot != customSlotChoice {
                customSlotChoice = allowCustomSlot
                revision &+= 1
                message = ""
                changed?()
            }
            return
        }
        if !hasInputChanges {
            choose(slot, entries: entries, allowCustomSlot: allowCustomSlot)
            message = ""
            return
        }
        acceptInput(
            source: source, key: key, path: path, dataVersion: dataVersion, gameVersion: gameVersion, acceptance: acceptance, selecting: slot,
            selectingCustomSlot: allowCustomSlot, current: current,
            accept: accept)
    }

    package func acceptInput(
        source: String, key: String, path: [NBTPath.Component], dataVersion: Int, gameVersion: Int? = nil, acceptance: String, selecting: Int? = nil,
        selectingCustomSlot: Bool = false,
        current: @escaping @MainActor () -> String, accept: @escaping @MainActor (String) -> Void
    ) {
        let amount: Int
        do { amount = try Self.quantity(countText, version: dataVersion) } catch {
            message = error.localizedDescription
            return
        }
        update(
            amount, source: source, key: key, path: path, dataVersion: dataVersion, gameVersion: gameVersion, acceptance: acceptance, selecting: selecting,
            selectingCustomSlot: selectingCustomSlot,
            current: current,
            accept: accept)
    }

    package func choose(_ slot: Int, entries: [Int: NBT], allowCustomSlot: Bool = false) {
        receiving = true
        defer { receiving = false }
        catalogChoice = false
        customSlotChoice = allowCustomSlot
        let value = Self.value(entries[slot])
        selected = slot
        item = value.item
        count = value.count
        loadedItem = item
        loadedCount = count
    }

    package func reconcile(entries: [Int: NBT], owner: InventoryOwner? = nil, slots: [Int]? = nil) {
        if !hasChanges {
            loadedOwner = owner
            let target = !customSlotChoice && entries[selected] == nil && slots?.contains(selected) == false ? slots?.first ?? selected : selected
            choose(target, entries: entries, allowCustomSlot: customSlotChoice)
        }
    }

    package func update(
        _ amount: Int, source: String, key: String, path: [NBTPath.Component], dataVersion: Int, gameVersion: Int? = nil, acceptance: String,
        selecting: Int? = nil, selectingCustomSlot: Bool = false,
        current: @escaping @MainActor () -> String, accept: @escaping @MainActor (String) -> Void
    ) {
        guard !busy else { return }
        guard amount == 0 || !item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "Choose an item for this slot. Your quantity is kept."
            return
        }
        let slot = selected
        let target = InventoryInputSession.Target(key: key, path: path, dataVersion: dataVersion, equipment: equipment, gameVersion: gameVersion)
        let state = historyState
        let input = input
        let update = Update()
        pendingUpdate = update
        busy = true
        message = ""
        work.start { [self] ticket in
            defer {
                update.finish(.failure(CancellationError()))
                if pendingUpdate === update {
                    pendingUpdate = nil
                    busy = false
                    changed?()
                }
            }
            do {
                let root = try await roots.read(source, worker: worker)
                let updated = try await worker.runCancellable { check in
                    let result = try Self.replacing(root, input: state, target: target, amount: amount, check: check)
                    return (try SNBT.encode(result.root), result.entries, result.owner, result.root)
                }
                guard work.accepts(ticket) else { return }
                guard current().utf8.elementsEqual(source.utf8) else {
                    throw WorldError.invalid("The NBT changed. Review this slot and use Set slot again.")
                }
                accept(updated.0)
                guard current().utf8.elementsEqual(updated.0.utf8) else {
                    throw WorldError.invalid("This source is no longer active. Open its inventory and try again.")
                }
                loadedOwner = updated.2
                roots.remember(updated.3, text: updated.0, replacing: source)
                if selected == slot {
                    let value = Self.value(updated.1[slot])
                    self.loadedItem = value.item
                    self.loadedCount = value.count
                }
                if self.input == input {
                    if let selecting {
                        choose(selecting, entries: updated.1, allowCustomSlot: selectingCustomSlot)
                    } else {
                        choose(slot, entries: updated.1, allowCustomSlot: input.allowCustomSlot)
                    }
                }
                message = "Slot \(slot) updated. \(acceptance)"
                update.finish(.success(()))
            } catch is CancellationError {
                update.finish(.failure(CancellationError()))
                if work.accepts(ticket) { message = "Slot update cancelled. Your input is kept; use Set slot to try again." }
            } catch {
                update.finish(.failure(error))
                if work.accepts(ticket) { message = error.localizedDescription }
            }
        }
        changed?()
    }

    package func cancel() {
        let wasBusy = busy
        let update = pendingUpdate
        pendingUpdate = nil
        update?.finish(.failure(CancellationError()))
        work.cancel()
        busy = false
        if wasBusy { message = "Inventory operation cancelled. Your input is kept; try again." }
        if update != nil { changed?() }
    }
    package func waitUntilIdle() async { await work.wait() }

    nonisolated private static func value(_ stack: NBT?) -> (item: String, count: Int) {
        (stack?["id"]?.text ?? "", ItemStackSchema.countTag(in: stack)?.integer ?? 1)
    }

    nonisolated private static func quantity(_ text: String, version: Int) throws -> Int {
        let maximum = ItemStackSchema(dataVersion: version).maximumCount
        guard let amount = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), (0...maximum).contains(amount) else {
            throw WorldError.invalid("Enter a whole number for Quantity (0…\(maximum)). Your input is kept.")
        }
        return amount
    }

    nonisolated static func prepare(
        _ root: NBT, input: HistoryState, target: InventoryInputSession.Target, check: () throws -> Void
    ) throws -> (root: NBT, state: HistoryState) {
        let amount = try quantity(input.count, version: target.dataVersion)
        let result = try replacing(root, input: input, target: target, amount: amount, check: check)
        let accepted = value(result.entries[input.selected])
        return (
            result.root,
            HistoryState(
                selected: input.selected, item: accepted.item, count: String(accepted.count), loadedItem: accepted.item, loadedCount: accepted.count,
                owner: result.owner, fromCatalog: false, allowCustomSlot: input.allowCustomSlot)
        )
    }

    nonisolated private static func replacing(
        _ root: NBT, input: HistoryState, target: InventoryInputSession.Target, amount: Int, check: () throws -> Void
    ) throws -> (root: NBT, entries: [Int: NBT], owner: InventoryOwner) {
        guard amount == 0 || !input.item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorldError.invalid("Choose an item for this slot. Your quantity is kept.")
        }
        let path = NBTPath(components: target.path)
        try InventoryOwner.check(input.owner, root: root, path: path)
        guard let container = path.value(in: root) else { throw WorldError.invalid("This inventory no longer exists") }
        try checkInput(
            container, slot: input.selected, key: target.key, item: input.item, count: amount,
            loadedItem: input.loadedItem, loadedCount: input.loadedCount, equipment: target.equipment)
        let updated =
            try target.equipment
            ? EntityEquipmentEditing.update(
                container, slot: input.selected, item: input.item, count: amount, dataVersion: target.dataVersion, gameVersion: target.gameVersion,
                fromCatalog: input.fromCatalog)
            : InventoryEditing.update(
                container, slot: input.selected, item: input.item, count: amount, dataVersion: target.dataVersion, key: target.key,
                gameVersion: target.gameVersion, fromCatalog: input.fromCatalog, allowCustomSlot: input.allowCustomSlot)
        try check()
        let stacks =
            try target.equipment ? EntityEquipmentEditing.items(updated, dataVersion: target.dataVersion) : InventoryEditing.items(updated, key: target.key)
        var entries: [Int: NBT] = [:]
        for stack in stacks {
            guard let slot = stack["Slot"]?.integer else { throw WorldError.invalid("Inventory item is missing its Slot") }
            entries[slot] = stack
        }
        let replacement = try path.replacing(in: root, with: updated)
        return (replacement, entries, try InventoryOwner(root: replacement, path: path.components))
    }

    nonisolated private static func checkInput(
        _ container: NBT, slot: Int, key: String, item: String, count: Int, loadedItem: String, loadedCount: Int, equipment: Bool = false
    ) throws {
        let entries = try equipment ? EntityEquipmentEditing.items(container) : InventoryEditing.items(container, key: key)
        let stack = entries.first { $0["Slot"]?.integer == slot }
        let value = Self.value(stack)
        let identifier = item.trimmingCharacters(in: .whitespacesAndNewlines)
        let desiredItem = identifier.contains(":") ? identifier : "minecraft:" + identifier
        guard value.item == loadedItem && value.count == loadedCount || value.item == desiredItem && value.count == count else {
            throw WorldError.invalid("This slot also changed in NBT. Review its current item ID and Quantity before accepting your input.")
        }
    }

    package func copyItem(
        source: String, key: String, path: [NBTPath.Component], dataVersion: Int, gameVersion: Int? = nil,
        baseline: @escaping @MainActor () async throws -> NBT? = { nil }, current: @escaping @MainActor () -> String,
        updateSource: (@MainActor (String) -> Void)? = nil,
        accept: @escaping @MainActor (InventoryItemCopy) -> Bool
    ) {
        guard !busy, !equipment else { return }
        guard !hasInputChanges || updateSource != nil else {
            message = "Accept the new item ID or Quantity before copying this item."
            return
        }
        let slot = selected
        let input = input
        let pending = hasInputChanges
        let loadedItem = loadedItem
        let loadedCount = loadedCount
        let owner = loadedOwner
        busy = true
        message = "Preparing item copy…"
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { busy = false } }
            do {
                let original = try await baseline()
                try Task.checkCancellation()
                let document = try await roots.read(source, worker: worker)
                let copy = try await worker.runCancellable { check in
                    let containerPath = NBTPath(components: path)
                    guard var container = containerPath.value(in: document) else { throw WorldError.invalid("This inventory no longer exists") }
                    if pending {
                        try InventoryOwner.check(owner, root: document, path: containerPath)
                        let maximum = ItemStackSchema(dataVersion: dataVersion).maximumCount
                        guard let amount = Int(input.count.trimmingCharacters(in: .whitespacesAndNewlines)), (0...maximum).contains(amount) else {
                            throw WorldError.invalid("Enter a whole number for Quantity (0…\(maximum)). Your input is kept.")
                        }
                        try Self.checkInput(container, slot: slot, key: key, item: input.item, count: amount, loadedItem: loadedItem, loadedCount: loadedCount)
                        container = try InventoryEditing.update(
                            container, slot: slot, item: input.item, count: amount, dataVersion: dataVersion, key: key, gameVersion: gameVersion,
                            fromCatalog: input.fromCatalog, allowCustomSlot: input.allowCustomSlot)
                    }
                    let replacement = try containerPath.replacing(in: document, with: container)
                    let text = pending ? try SNBT.encode(replacement) : source
                    let copied = try InventoryItemCopy.read(text, slot: slot, key: key, path: path, dataVersion: dataVersion, baseline: original, check: check)
                    let entries = try InventoryEditing.items(container, key: key)
                    return (
                        copied, text, Dictionary(uniqueKeysWithValues: entries.map { ($0["Slot"]!.integer!, $0) }),
                        try InventoryOwner(root: replacement, path: path), replacement
                    )
                }
                guard work.accepts(ticket) else { return }
                guard current().utf8.elementsEqual(source.utf8) else {
                    message = "The NBT changed. Review this slot and use Edit item copy again."
                    return
                }
                guard pending ? self.input == input : !hasInputChanges else {
                    message = "New slot input is waiting. Use Edit item copy again to include it."
                    return
                }
                if pending {
                    updateSource?(copy.1)
                    guard current().utf8.elementsEqual(copy.1.utf8) else {
                        message = "This source is no longer active. Open its inventory and try again."
                        return
                    }
                    loadedOwner = copy.3
                    roots.remember(copy.4, text: copy.1, replacing: source)
                    choose(slot, entries: copy.2, allowCustomSlot: input.allowCustomSlot)
                }
                message =
                    accept(copy.0)
                    ? "Item copy opened. The original slot and source file are unchanged."
                    : "This source is no longer active. Open its inventory and try again."
            } catch is CancellationError {
                if work.accepts(ticket) { message = "Item copy cancelled. Use Edit item copy to try again." }
            } catch { if work.accepts(ticket) { message = error.localizedDescription } }
        }
    }
}
