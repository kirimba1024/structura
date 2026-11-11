import Diagnostics
import Synchronization
import XCTest

@MainActor final class ProcessMemoryObservationTests: XCTestCase {
    func testShortOperationUsesBoundariesAndDoesNotTreatTheLifetimePeakAsItsMaximum() async throws {
        let source = MemoryProbeSource([memory(100), memory(80)])
        let (result, observation) = await ProcessMemory.observing(every: .seconds(10), read: source.read) { 7 }
        XCTAssertEqual(try result.get(), 7)
        XCTAssertEqual(observation.attemptedSamples, 2)
        XCTAssertEqual(observation.maximumResidentBytes, 100)
        XCTAssertEqual(observation.after?.residentBytes, 80)
        XCTAssertEqual(observation.before?.peakResidentBytes, 9999)
        XCTAssertFalse(source.onMainThread)
    }

    func testPeriodicPeakAndMissingProbeRemainVisibleAndSamplingStopsAtReturn() async throws {
        let peak = expectation(description: "Periodic peak observed")
        let source = MemoryProbeSource([memory(100), memory(200), nil], signalAt: 1) { peak.fulfill() }
        let (result, observation) = await ProcessMemory.observing(every: .milliseconds(10), read: source.read) { @MainActor in
            await self.fulfillment(of: [peak], timeout: 2)
            return true
        }
        XCTAssertTrue(try result.get())
        XCTAssertEqual(observation.maximumResidentBytes, 200)
        XCTAssertGreaterThanOrEqual(observation.attemptedSamples, 3)
        XCTAssertGreaterThanOrEqual(observation.unavailableSamples, 1)
        XCTAssertNil(observation.after)
        let attempts = source.attempts
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(source.attempts, attempts)
        XCTAssertFalse(source.onMainThread)
    }

    func testCancellationKeepsTheFailureAndFinalProbeWithoutLeavingTheSamplerRunning() async throws {
        let began = expectation(description: "Baseline observed")
        let source = MemoryProbeSource([memory(100)], signalAt: 0) { began.fulfill() }
        let task = Task {
            await ProcessMemory.observing(every: .milliseconds(10), read: source.read) {
                try await Task.sleep(for: .seconds(30))
                return true
            }
        }
        await fulfillment(of: [began], timeout: 2)
        task.cancel()
        let (result, observation) = await task.value
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNotNil(observation.after)
        XCTAssertTrue(observation.samplingCancelled)
        let attempts = source.attempts
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(source.attempts, attempts)
    }

    func testUnavailableMeasurementsStayUnknown() async throws {
        let source = MemoryProbeSource([nil])
        let (_, observation) = await ProcessMemory.observing(every: .seconds(10), read: source.read) { true }
        XCTAssertNil(observation.maximumResidentBytes)
        XCTAssertEqual(observation.attemptedSamples, observation.unavailableSamples)
        XCTAssertTrue(observation.fields["max_observed_rss_bytes"] is NSNull)
    }

    private func memory(_ resident: UInt64) -> ProcessMemory {
        ProcessMemory(residentBytes: resident, peakResidentBytes: 9999, footprintBytes: resident + 10, compressedBytes: resident / 10, virtualBytes: 10000)
    }
}

private final class MemoryProbeSource: Sendable {
    private struct State {
        var attempts = 0
        var onMainThread = false
    }
    private let state = Mutex(State())
    private let values: [ProcessMemory?]
    private let signalAt: Int
    private let signal: @Sendable () -> Void
    var attempts: Int { state.withLock { $0.attempts } }
    var onMainThread: Bool { state.withLock { $0.onMainThread } }

    init(_ values: [ProcessMemory?], signalAt: Int = -1, signal: @escaping @Sendable () -> Void = {}) {
        self.values = values
        self.signalAt = signalAt
        self.signal = signal
    }

    func read() -> ProcessMemory? {
        let index = state.withLock { value in
            let index = value.attempts
            value.attempts += 1
            value.onMainThread = value.onMainThread || Thread.isMainThread
            return index
        }
        if index == signalAt { signal() }
        return values[min(index, values.count - 1)]
    }
}
