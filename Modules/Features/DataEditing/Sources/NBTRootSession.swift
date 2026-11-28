import Concurrency
import Formats
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class NBTRootSession {
    package private(set) var source: String?
    package private(set) var root: NBT?
    package private(set) var revision = UUID()
    private var reading: Task<NBT, Error>?
    private var requested: String?
    private var prepared: (text: String, root: NBT)?
    private var generation: UInt64 = 0
    private let decode: @Sendable (String, @Sendable () throws -> Void) throws -> NBT

    package init(decode: @escaping @Sendable (String, @Sendable () throws -> Void) throws -> NBT = { try SNBT.decode($0, check: $1) }) {
        self.decode = decode
    }

    package convenience init(root: NBT, text: String) {
        self.init()
        self.root = root
        source = text
    }

    package func read(_ text: String, worker: WorkPool) async throws -> NBT {
        try Task.checkCancellation()
        if source?.utf8.elementsEqual(text.utf8) == true, let root {
            if reading != nil { cancelReading() }
            return root
        }
        if let prepared, prepared.text.utf8.elementsEqual(text.utf8) {
            clear()
            root = prepared.root
            source = text
            return prepared.root
        }
        let task: Task<NBT, Error>
        if requested?.utf8.elementsEqual(text.utf8) == true, let reading {
            task = reading
        } else {
            cancelReading()
            let decode = decode
            task = Task { try await worker.runCancellable { check in try decode(text, check) } }
            reading = task
            requested = text
        }
        let ticket = generation
        do {
            let value = try await task.value
            try Task.checkCancellation()
            guard ticket == generation else { throw CancellationError() }
            if source?.utf8.elementsEqual(text.utf8) != true { revision = UUID() }
            root = value
            source = text
            reading = nil
            requested = nil
            return value
        } catch {
            if ticket == generation, !(error is CancellationError) {
                clear()
            }
            throw error
        }
    }

    package func remember(_ root: NBT, text: String, replacing previous: String) {
        guard source?.utf8.elementsEqual(previous.utf8) == true else { return }
        clear()
        self.root = root
        source = text
    }

    package func prepare(_ root: NBT, text: String, replacing previous: String) {
        guard source?.utf8.elementsEqual(previous.utf8) == true else { return }
        prepared = (text, root)
    }

    package func clear() {
        cancelReading()
        source = nil
        root = nil
        revision = UUID()
    }

    private func cancelReading() {
        generation &+= 1
        reading?.cancel()
        reading = nil
        requested = nil
        prepared = nil
    }
}
