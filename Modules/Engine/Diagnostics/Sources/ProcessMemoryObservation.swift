import Foundation

package struct ProcessMemoryObservation: Sendable {
    package let before: ProcessMemory?
    package let after: ProcessMemory?
    package let maximumResidentBytes: UInt64?
    package let maximumFootprintBytes: UInt64?
    package let maximumCompressedBytes: UInt64?
    package let attemptedSamples: Int
    package let unavailableSamples: Int
    package let unobservedIntervals: Int
    package let samplingCancelled: Bool
    package let intervalMilliseconds: Double
    package let elapsedMilliseconds: Double
    package let maximumGapMilliseconds: Double

    package var fields: [String: Any] {
        [
            "before": before?.fields as Any? ?? NSNull(), "after": after?.fields as Any? ?? NSNull(),
            "max_observed_rss_bytes": maximumResidentBytes as Any? ?? NSNull(),
            "max_observed_footprint_bytes": maximumFootprintBytes as Any? ?? NSNull(),
            "max_observed_compressed_bytes": maximumCompressedBytes as Any? ?? NSNull(),
            "attempted_samples": attemptedSamples, "unavailable_samples": unavailableSamples, "unobserved_intervals_lower_bound": unobservedIntervals,
            "sampling_cancelled": samplingCancelled,
            "interval_ms": intervalMilliseconds, "elapsed_ms": elapsedMilliseconds, "max_gap_ms": maximumGapMilliseconds,
            "peak_kind": "Maximum sampled value; lower bound, not the exact operation peak",
        ]
    }
}

extension ProcessMemory {
    package static func observing<Value: Sendable>(
        every interval: Duration = .milliseconds(100),
        read: @escaping @Sendable () -> ProcessMemory? = { ProcessMemory.read() },
        operation: @Sendable () async throws -> Value
    ) async -> (Result<Value, Error>, ProcessMemoryObservation) {
        precondition(interval > .zero)
        let components = interval.components
        let period = Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
        let first = await Task.detached(priority: .utility) { (ProcessInfo.processInfo.systemUptime, read()) }.value
        let sampling = Task.detached(priority: .utility) {
            var samples = MemoryObservationSamples(at: first.0, value: first.1, period: period / 1000)
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { break }
                guard !Task.isCancelled else { break }
                samples.append(read(), at: ProcessInfo.processInfo.systemUptime)
            }
            return samples
        }
        let result: Result<Value, Error> = await withTaskCancellationHandler {
            do { return .success(try await operation()) } catch { return .failure(error) }
        } onCancel: {
            sampling.cancel()
        }
        sampling.cancel()
        var samples = await sampling.value
        let last = await Task.detached(priority: .utility) { (ProcessInfo.processInfo.systemUptime, read()) }.value
        samples.append(last.1, at: last.0)
        let elapsed = max(0, (last.0 - first.0) * 1000)
        return (
            result,
            ProcessMemoryObservation(
                before: first.1, after: last.1, maximumResidentBytes: samples.resident,
                maximumFootprintBytes: samples.footprint, maximumCompressedBytes: samples.compressed, attemptedSamples: samples.count,
                unavailableSamples: samples.unavailable, unobservedIntervals: samples.unobserved, samplingCancelled: Task.isCancelled,
                intervalMilliseconds: period, elapsedMilliseconds: elapsed, maximumGapMilliseconds: samples.maximumGap * 1000)
        )
    }
}

private struct MemoryObservationSamples: Sendable {
    var count = 0
    var unavailable = 0
    var resident: UInt64?
    var footprint: UInt64?
    var compressed: UInt64?
    var maximumGap = 0.0
    var unobserved = 0
    let period: Double
    var lastAt: Double

    init(at: Double, value: ProcessMemory?, period: Double) {
        lastAt = at
        self.period = period
        append(value, at: at)
    }

    mutating func append(_ value: ProcessMemory?, at time: Double) {
        count += 1
        let gap = max(0, time - lastAt)
        maximumGap = max(maximumGap, gap)
        lastAt = time
        unobserved += max(0, Int(gap / period) - 1)
        guard let value else {
            unavailable += 1
            return
        }
        resident = max(resident ?? value.residentBytes, value.residentBytes)
        footprint = max(footprint ?? value.footprintBytes, value.footprintBytes)
        compressed = max(compressed ?? value.compressedBytes, value.compressedBytes)
    }
}
