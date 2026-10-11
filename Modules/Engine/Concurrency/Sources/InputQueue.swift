import Foundation

@MainActor package final class InputQueue<Element: Sendable> {
    package struct Ticket: Equatable, Sendable {
        fileprivate let id = UUID()
        package let generation: UInt64
        package init(generation: UInt64) {
            self.generation = generation
        }
    }

    private struct Motion: Sendable {
        let value: Element
        let version: UInt64
    }

    private let orderedCapacity: Int
    private var current = Ticket(generation: 0)
    private var motions: AsyncStream<Motion>.Continuation?
    private var ordered: AsyncStream<Element>.Continuation?
    private var motionCount = 0
    private var orderedCount = 0
    private var motionVersion: UInt64 = 0
    private var task: Task<Void,Never>?
    package var running: Bool { task != nil }

    package init(orderedCapacity: Int = 16) {
        precondition(orderedCapacity > 0)
        self.orderedCapacity = orderedCapacity
    }

    deinit { task?.cancel(); motions?.finish(); ordered?.finish() }

    @discardableResult
    package func send(_ value: Element,ordered preserveOrder: Bool = false,
              process: @escaping @MainActor (Element,Bool,Ticket) async -> Void,
              finished: @escaping @MainActor (Ticket) -> Void = { _ in }) -> Bool {
        if task == nil { start(process: process,finished: finished) }
        if preserveOrder {
            guard case .enqueued? = ordered?.yield(value) else { return false }
            orderedCount += 1
            motionVersion &+= 1
            return true
        }
        switch motions?.yield(Motion(value: value,version: motionVersion)) {
        case .enqueued?: motionCount += 1; return true
        case .dropped?: return true
        default: return false
        }
    }

    package func accepts(_ ticket: Ticket) -> Bool { current == ticket && !Task.isCancelled }

    package func cancel() {
        current = Ticket(generation: current.generation &+ 1)
        task?.cancel()
        finish()
    }

    package func waitUntilIdle() async {
        while let task { await task.value }
    }

    private func start(process: @escaping @MainActor (Element,Bool,Ticket) async -> Void,
                       finished: @escaping @MainActor (Ticket) -> Void) {
        current = Ticket(generation: current.generation &+ 1)
        let ticket = current
        let motionStream = AsyncStream<Motion>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let orderedStream = AsyncStream<Element>.makeStream(bufferingPolicy: .bufferingOldest(orderedCapacity))
        motions = motionStream.continuation; ordered = orderedStream.continuation
        task = Task { [weak self] in
            guard let self else { return }
            var motionIterator = motionStream.stream.makeAsyncIterator()
            var orderedIterator = orderedStream.stream.makeAsyncIterator()
            while accepts(ticket) {
                let value: Element,preserveOrder: Bool
                if orderedCount > 0 {
                    guard let next = await orderedIterator.next(),accepts(ticket) else { return }
                    orderedCount -= 1
                    value = next; preserveOrder = true
                } else if motionCount > 0 {
                    guard let next = await motionIterator.next(),accepts(ticket) else { return }
                    motionCount -= 1
                    guard next.version == motionVersion else { continue }
                    value = next.value; preserveOrder = false
                } else {
                    finish()
                    finished(ticket)
                    return
                }
                await process(value,preserveOrder,ticket)
            }
        }
    }

    private func finish() {
        motions?.finish(); ordered?.finish()
        motions = nil; ordered = nil; task = nil
        motionCount = 0; orderedCount = 0
    }
}
