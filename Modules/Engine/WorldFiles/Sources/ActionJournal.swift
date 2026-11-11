import Foundation
import Synchronization
import Voxel
import os

package struct JournalStatistics: Codable, Sendable {
    package var queued = 0
    package var queuedBytes = 0
    package var peakQueued = 0
    package var peakQueuedBytes = 0
    package var written = 0
    package var dropped = 0
    package var coalesced = 0
    package var failures = 0
    package var writeMilliseconds = 0.0
    package var lastError: String?
    package init(
        queued: Int = 0, queuedBytes: Int = 0, peakQueued: Int = 0, peakQueuedBytes: Int = 0, written: Int = 0, dropped: Int = 0, coalesced: Int = 0,
        failures: Int = 0, writeMilliseconds: Double = 0.0, lastError: String? = nil
    ) {
        self.queued = queued
        self.queuedBytes = queuedBytes
        self.peakQueued = peakQueued
        self.peakQueuedBytes = peakQueuedBytes
        self.written = written
        self.dropped = dropped
        self.coalesced = coalesced
        self.failures = failures
        self.writeMilliseconds = writeMilliseconds
        self.lastError = lastError
    }
}

package final class ActionJournal: Sendable {
    package static let limit = 4 << 20
    package static let recordLimit = 16 << 10
    package static let snapshotLimit = 64 << 10
    package let file: URL
    private struct Record: Sendable {
        let fields: [String: String]?
        let performance: Data?
        let bytes: Int
        let important: Bool
    }
    private struct State {
        var pending: [Record] = []
        var active = false
        var statistics = JournalStatistics()
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "Structura diagnostic journal", qos: .utility)
    private let countLimit: Int
    private let byteLimit: Int
    private let beforeWrite: @Sendable () throws -> Void
    private let logger = Logger(subsystem: "Structura", category: "Journal")
    package var statistics: JournalStatistics { state.withLock { $0.statistics } }
    package var hasPendingRecords: Bool { state.withLock { $0.active } }

    package init(directory: URL, countLimit: Int = 256, byteLimit: Int = 256 << 10, beforeWrite: @escaping @Sendable () throws -> Void = {}) {
        file = directory.appendingPathComponent("actions.jsonl")
        self.countLimit = max(1, countLimit)
        self.byteLimit = max(1, byteLimit)
        self.beforeWrite = beforeWrite
    }

    package func write(_ fields: [String: String]) {
        let bytes = fields.reduce(512) { $0 + $1.key.utf8.count + $1.value.utf8.count + 64 }
        guard bytes <= Self.recordLimit else {
            state.withLock { $0.statistics.dropped += 1 }
            return
        }
        enqueue(
            Record(
                fields: fields, performance: nil, bytes: bytes, important: fields["kind"] == "issue" || fields["kind"] == "action" && fields["status"] != nil))
    }

    package func writePerformance(_ data: Data) {
        guard data.count <= Self.snapshotLimit else {
            state.withLock { $0.statistics.dropped += 1 }
            return
        }
        enqueue(Record(fields: nil, performance: data, bytes: data.count + 512, important: false))
    }

    package func waitUntilIdle() async {
        await withCheckedContinuation { continuation in
            let ready = state.withLock {
                if !$0.active { return true }
                $0.waiters.append(continuation)
                return false
            }
            if ready { continuation.resume() }
        }
    }

    private func enqueue(_ record: Record) {
        let start = state.withLock {
            defer { $0.statistics.queued = $0.pending.count }
            guard record.bytes <= byteLimit else {
                $0.statistics.dropped += 1
                return false
            }
            if record.performance != nil, let index = $0.pending.firstIndex(where: { $0.performance != nil }) {
                $0.statistics.queuedBytes -= $0.pending.remove(at: index).bytes
                $0.statistics.coalesced += 1
            }
            let reserve = min(32, countLimit / 4)
            let allowed = record.important ? countLimit : countLimit - reserve
            while $0.pending.count >= allowed || $0.statistics.queuedBytes + record.bytes > byteLimit {
                guard let index = $0.pending.firstIndex(where: { !$0.important }) ?? (record.important && !$0.pending.isEmpty ? 0 : nil) else {
                    $0.statistics.dropped += 1
                    return false
                }
                $0.statistics.queuedBytes -= $0.pending.remove(at: index).bytes
                $0.statistics.dropped += 1
            }
            $0.pending.append(record)
            $0.statistics.queued = $0.pending.count
            $0.statistics.queuedBytes += record.bytes
            $0.statistics.peakQueued = max($0.statistics.peakQueued, $0.pending.count)
            $0.statistics.peakQueuedBytes = max($0.statistics.peakQueuedBytes, $0.statistics.queuedBytes)
            let start = !$0.active
            $0.active = true
            return start
        }
        if start { queue.async { self.consume() } }
    }

    private func consume() {
        while true {
            let (record, waiters) = state.withLock {
                guard !$0.pending.isEmpty else {
                    $0.active = false
                    let waiters = $0.waiters
                    $0.waiters.removeAll()
                    return (nil as Record?, waiters)
                }
                let record = $0.pending.removeFirst()
                $0.statistics.queued = $0.pending.count
                $0.statistics.queuedBytes -= record.bytes
                return (record, [] as [CheckedContinuation<Void, Never>])
            }
            for waiter in waiters { waiter.resume() }
            guard let record else { return }
            let started = ProcessInfo.processInfo.systemUptime
            do {
                try beforeWrite()
                var fields = record.fields ?? [:]
                if let data = record.performance {
                    let target = file.deletingLastPathComponent().appendingPathComponent("performance.json")
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: target, options: .atomic)
                    fields = ["kind": "performance", "time": Date().ISO8601Format(), "report": String(decoding: data, as: UTF8.self)]
                }
                try append(fields)
                state.withLock { $0.statistics.written += 1 }
            } catch {
                let text = String(error.localizedDescription.prefix(1024))
                let first = state.withLock {
                    $0.statistics.failures += 1
                    $0.statistics.lastError = text
                    return $0.statistics.failures == 1
                }
                if first { logger.error("Diagnostic journal write failed: \(text,privacy: .private)") }
            }
            state.withLock { $0.statistics.writeMilliseconds += (ProcessInfo.processInfo.systemUptime - started) * 1000 }
        }
    }

    private func append(_ fields: [String: String]) throws {
        var line = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        line.append(10)
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = try? manager.attributesOfItem(atPath: file.path)[.size] as? Int, size + line.count > Self.limit {
            let previous = file.deletingLastPathComponent().appendingPathComponent("actions.1.jsonl")
            if manager.fileExists(atPath: previous.path) { try manager.removeItem(at: previous) }
            try manager.moveItem(at: file, to: previous)
        }
        if manager.fileExists(atPath: file.path) {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: file, options: .atomic)
        }
    }
}
