import Foundation

@MainActor package final class InputQueue<Element: Sendable> {
    package typealias Ticket = OperationTicket

    private struct Input: Sendable {
        let value: Element
        let process: @MainActor (Element, Bool, Ticket) async -> Void
    }

    private struct Motion: Sendable {
        let input: Input
        let version: UInt64
    }

    private let orderedCapacity: Int
    private var current = Ticket(generation: 0)
    private var motions: AsyncStream<Motion>.Continuation?
    private var ordered: AsyncStream<Input>.Continuation?
    private var finished: (@MainActor (Ticket) -> Void)?
    private var motionCount = 0
    private var orderedCount = 0
    private var motionVersion: UInt64 = 0
    private var task: Task<Void, Never>?
    package var running: Bool { task != nil }

    package init(orderedCapacity: Int = 16) {
        precondition(orderedCapacity > 0)
        self.orderedCapacity = orderedCapacity
    }

    deinit {
        task?.cancel()
        motions?.finish()
        ordered?.finish()
    }

    @discardableResult
    package func send(
        _ value: Element, ordered preserveOrder: Bool = false,
        process: @escaping @MainActor (Element, Bool, Ticket) async -> Void,
        finished: (@MainActor (Ticket) -> Void)? = nil
    ) -> Bool {
        if task == nil { start() }
        let input = Input(value: value, process: process)
        if preserveOrder {
            guard case .enqueued? = ordered?.yield(input) else { return false }
            orderedCount += 1
            motionVersion &+= 1
            if let finished { self.finished = finished }
            return true
        }
        switch motions?.yield(Motion(input: input, version: motionVersion)) {
        case .enqueued?: motionCount += 1
        case .dropped?: break
        default: return false
        }
        if let finished { self.finished = finished }
        return true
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

    private func start() {
        current = Ticket(generation: current.generation &+ 1)
        let ticket = current
        let motionStream = AsyncStream<Motion>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let orderedStream = AsyncStream<Input>.makeStream(bufferingPolicy: .bufferingOldest(orderedCapacity))
        motions = motionStream.continuation
        ordered = orderedStream.continuation
        task = Task { [weak self] in
            guard let self else { return }
            var motionIterator = motionStream.stream.makeAsyncIterator()
            var orderedIterator = orderedStream.stream.makeAsyncIterator()
            while accepts(ticket) {
                let input: Input
                let preserveOrder: Bool
                if orderedCount > 0 {
                    guard let next = await orderedIterator.next(), accepts(ticket) else { return }
                    orderedCount -= 1
                    input = next
                    preserveOrder = true
                } else if motionCount > 0 {
                    guard let next = await motionIterator.next(), accepts(ticket) else { return }
                    motionCount -= 1
                    guard next.version == motionVersion else { continue }
                    input = next.input
                    preserveOrder = false
                } else {
                    let completed = finished
                    finish()
                    completed?(ticket)
                    return
                }
                await input.process(input.value, preserveOrder, ticket)
            }
        }
    }

    private func finish() {
        motions?.finish()
        ordered?.finish()
        motions = nil
        ordered = nil
        task = nil
        finished = nil
        motionCount = 0
        orderedCount = 0
    }
}
