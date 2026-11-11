import Concurrency
import Document
import Formats
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class NBTFieldSession {
    package private(set) var root: NBT?
    package private(set) var rows: [NBTRow] = []
    package private(set) var problem = ""
    package private(set) var source: String?
    package private(set) var rootID = UUID()
    private var prepared: (text: String, root: NBT)?
    private var generation: UInt64 = 0
    private let worker: WorkPool

    package init(worker: WorkPool) { self.worker = worker }

    package func refresh(_ text: String, expanded: Set<[NBTPath.Component]>, search: String, paths: [[NBTPath.Component]]? = nil, allExpanded: Bool = false)
        async
    {
        generation &+= 1
        let ticket = generation
        let cached = source?.utf8.elementsEqual(text.utf8) == true ? root : prepared?.text.utf8.elementsEqual(text.utf8) == true ? prepared?.root : nil
        do {
            let result = try await worker.runCancellable { check in
                let root = try cached ?? SNBT.decode(text, check: check)
                let rows =
                    try search.isEmpty
                    ? NBTOutline.rows(root, expanded: expanded, paths: paths, allExpanded: allExpanded, check: check)
                    : NBTOutline.matches(root, text: search, paths: paths, check: check)
                return (root, rows)
            }
            guard generation == ticket, !Task.isCancelled else { return }
            if source?.utf8.elementsEqual(text.utf8) != true { rootID = UUID() }
            source = text
            root = result.0
            rows = result.1
            problem = ""
            prepared = nil
        } catch is CancellationError {} catch {
            guard generation == ticket, !Task.isCancelled else { return }
            source = nil
            root = nil
            rows = []
            prepared = nil
            problem = text.isEmpty ? "Inspect a block or find creatures to see their fields." : "The NBT text has an error: \(error.localizedDescription)"
        }
    }

    package func replacing(_ text: String, at path: [NBTPath.Component], with draft: String, player: Bool) async throws -> String {
        let cached = source?.utf8.elementsEqual(text.utf8) == true ? root : nil
        let result = try await worker.runCancellable { check in
            let root = try cached ?? SNBT.decode(text, check: check)
            if player, let rule = NBTFieldRule.player(path), let value = NBTPath(components: path).value(in: root) {
                try rule.validate(NBTOutline.value(draft, like: value))
            }
            let updated = try NBTOutline.replacing(root, at: path, text: draft)
            try check()
            return (try SNBT.encode(updated), updated)
        }
        try Task.checkCancellation()
        prepared = (result.0, result.1)
        return result.0
    }
}

@Observable @MainActor package final class NBTTreeInput {
    package struct Field: Equatable, Sendable {
        package let id = UUID()
        package var row: NBTRow
        package var draft: String
        package let original: String
        package let source: String
        package var inline: Bool
        package var feedback = ""
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.row.path == rhs.row.path && lhs.draft.utf8.elementsEqual(rhs.draft.utf8)
                && lhs.original.utf8.elementsEqual(rhs.original.utf8) && lhs.source.utf8.elementsEqual(rhs.source.utf8)
        }
    }

    package var field: Field? { didSet { changed?() } }
    package var expanded = Set<[NBTPath.Component]>()
    package var search = ""
    package var changed: (@MainActor () -> Void)?
    package private(set) var busy = false
    private var fields: NBTFieldSession?
    private var generation: UInt64 = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    package var hasChanges: Bool { field.map { !$0.draft.utf8.elementsEqual($0.original.utf8) } ?? false }

    package init() {}

    package func fieldSession(worker: WorkPool) -> NBTFieldSession {
        if let fields { return fields }
        let fields = NBTFieldSession(worker: worker)
        self.fields = fields
        return fields
    }

    package func choose(_ row: NBTRow, value: NBT, source: String, inline: Bool = false) {
        if hasChanges {
            cancel()
            field?.inline = false
            field?.feedback = "Set or cancel this field before choosing another value; your input is kept."
            return
        }
        let text = NBTOutline.editingText(value)
        field = Field(row: row, draft: text, original: text, source: source, inline: inline)
    }

    package func refresh(_ root: NBT?, source: String) {
        guard let field else { return }
        if hasChanges, !field.source.utf8.elementsEqual(source.utf8) {
            self.field?.feedback = "The NBT changed while this field was being edited. Your input is kept; cancel it to review the current value."
            return
        }
        guard let root, let value = NBTPath(components: field.row.path).value(in: root) else {
            self.field = nil
            return
        }
        if field.source.utf8.elementsEqual(source.utf8) {
            self.field?.row = NBTOutline.row(value, path: field.row.path)
        } else {
            choose(NBTOutline.row(value, path: field.row.path), value: value, source: source)
        }
    }

    package func replacing(_ field: Field, using fields: NBTFieldSession, player: Bool) async throws -> String? {
        guard field.row.editable, self.field?.id == field.id, self.field?.draft.utf8.elementsEqual(field.draft.utf8) == true else { return nil }
        guard !busy else { throw WorldError.invalid("Wait for the current field update to finish") }
        let ticket = generation
        busy = true
        defer {
            busy = false
            let waiting = waiters
            waiters = []
            for waiter in waiting { waiter.resume() }
        }
        let updated = try await fields.replacing(field.source, at: field.row.path, with: field.draft, player: player)
        guard !Task.isCancelled, generation == ticket, self.field?.id == field.id, self.field?.draft.utf8.elementsEqual(field.draft.utf8) == true else {
            return nil
        }
        self.field?.inline = false
        self.field?.feedback = player ? "Updated \(field.row.pathText); Save player accepts it" : "Updated \(field.row.pathText); Preview NBT shows it"
        return updated
    }

    package func accept(_ field: Field, source: String) {
        guard self.field?.id == field.id, self.field?.draft.utf8.elementsEqual(field.draft.utf8) == true else { return }
        self.field = Field(row: field.row, draft: field.draft, original: field.draft, source: source, inline: false, feedback: self.field?.feedback ?? "")
    }

    package func acceptAll(worker: WorkPool, player: Bool = false, current: @escaping @MainActor () -> String, accept: @escaping @MainActor (String) -> Void)
        async throws
    {
        while busy { await withCheckedContinuation { waiters.append($0) } }
        try Task.checkCancellation()
        guard hasChanges, let field else { return }
        guard current().utf8.elementsEqual(field.source.utf8) else {
            let message = "The NBT changed while this field was being edited. Your input is kept; cancel it to review the current value."
            self.field?.feedback = message
            throw WorldError.invalid(message)
        }
        guard let updated = try await replacing(field, using: fieldSession(worker: worker), player: player), current().utf8.elementsEqual(field.source.utf8)
        else {
            throw WorldError.invalid("New input arrived. Review it and try again; your field value is kept.")
        }
        accept(updated)
        guard current().utf8.elementsEqual(updated.utf8) else { throw CancellationError() }
        self.accept(field, source: updated)
    }

    package func cancel() { generation &+= 1 }

    package func discard() {
        cancel()
        field = nil
    }

    package func restoreNavigation(from other: NBTTreeInput) {
        expanded = other.expanded
        search = other.search
        field = other.field
    }
}
