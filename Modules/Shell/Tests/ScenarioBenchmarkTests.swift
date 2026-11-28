import Concurrency
import Diagnostics
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ScenarioBenchmarkTests: XCTestCase {
    func testOperationFailureKeepsOnlyVerifiedSamplesAndItsReason() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mode = WorkScheduler.shared.report().mode
        defer {
            try? FileManager.default.removeItem(at: directory)
            WorkScheduler.shared.configure(mode, profile: DiagnosticLogging.profile)
        }
        let benchmark = try ScenarioBenchmark(test: self, directory: directory, mode: .off, repetitions: 3)
        var calls = 0
        do {
            try await benchmark.measure(
                "partial", fixture: Data([1, 2, 3]), units: 1, budget: 1000,
                operation: {
                    calls += 1
                    if calls == 3 { throw WorldError.invalid("Source stopped during the second sample") }
                    return calls
                }, verify: { XCTAssertGreaterThan($0, 0) })
            XCTFail("The scenario must propagate its failure")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Source stopped")) }
        let report = try report(directory, "partial")
        XCTAssertEqual(report["status"] as? String, "failed")
        XCTAssertTrue((report["reason"] as? String)?.contains("Source stopped") == true)
        XCTAssertEqual((report["samples"] as? [[String: Any]])?.count, 1)
        XCTAssertNil(report["work"])
    }

    func testBudgetFailureIsSavedAndCannotBecomeACompletedScenario() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mode = WorkScheduler.shared.report().mode
        defer {
            try? FileManager.default.removeItem(at: directory)
            WorkScheduler.shared.configure(mode, profile: DiagnosticLogging.profile)
        }
        let benchmark = try ScenarioBenchmark(test: self, directory: directory, mode: .off, repetitions: 1)
        do {
            try await benchmark.measure(
                "budget", fixture: Data([1]), units: 1, budget: 0,
                operation: {
                    await Task.yield()
                    return 1
                }, verify: { XCTAssertEqual($0, 1) })
            XCTFail("The scenario must enforce its absolute budget")
        } catch { XCTAssertTrue(error.localizedDescription.contains("budget")) }
        let report = try report(directory, "budget")
        XCTAssertEqual(report["status"] as? String, "failed")
        XCTAssertEqual((report["samples"] as? [[String: Any]])?.count, 0)
    }

    func testCompletedScenarioRecordsThermalBoundariesAndMetalConfiguration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mode = WorkScheduler.shared.report().mode
        defer {
            try? FileManager.default.removeItem(at: directory)
            WorkScheduler.shared.configure(mode, profile: DiagnosticLogging.profile)
        }
        let benchmark = try ScenarioBenchmark(test: self, directory: directory, mode: .off, repetitions: 2)
        try await benchmark.measure(
            "complete", fixture: Data([1]), units: 1, budget: 1000, resources: .init(cpuMilliseconds: 2, residentBytes: 4096, footprintBytes: 8192),
            operation: { 7 }, verify: { XCTAssertEqual($0, 7) })
        let report = try report(directory, "complete")
        let samples = try XCTUnwrap(report["samples"] as? [[String: Any]])
        XCTAssertEqual(report["format"] as? Int, 2)
        XCTAssertEqual(report["status"] as? String, "complete")
        XCTAssertEqual(report["processID"] as? Int, Int(ProcessInfo.processInfo.processIdentifier))
        XCTAssertEqual(samples.count, 2)
        let allowances = try XCTUnwrap(report["resourceAllowances"] as? [String: Double])
        XCTAssertEqual(allowances, ["cpuMilliseconds": 2, "residentBytes": 4096, "footprintBytes": 8192])
        for sample in samples {
            XCTAssertTrue((0...3).contains(try XCTUnwrap(sample["thermalBefore"] as? Int)))
            XCTAssertTrue((0...3).contains(try XCTUnwrap(sample["thermalAfter"] as? Int)))
            if ProcessMemory.read() != nil { XCTAssertNotNil(sample["footprintBefore"]) }
        }
        let environment = try XCTUnwrap(report["environment"] as? [String: String])
        for key in ["MTL_DEBUG_LAYER", "MTL_SHADER_VALIDATION", "MTL_CAPTURE_ENABLED", "metal_capture_active", "gpu_device_type"] {
            XCTAssertNotNil(environment[key])
        }
    }

    func testFirstUseRecordsTheFirstOperationAndTenRepeats() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mode = WorkScheduler.shared.report().mode
        defer {
            try? FileManager.default.removeItem(at: directory)
            WorkScheduler.shared.configure(mode, profile: DiagnosticLogging.profile)
        }
        let benchmark = try ScenarioBenchmark(test: self, directory: directory, mode: .off, repetitions: 11)
        var calls = 0
        var verified: [Int] = []
        try await benchmark.measure(
            "first-use", fixture: Data([1]), units: 1, cache: "first-then-repeated", budget: 1000, warmUp: false,
            operation: {
                calls += 1
                return calls
            }, verify: { verified.append($0) })
        let report = try report(directory, "first-use")
        XCTAssertEqual(verified, Array(1...11))
        XCTAssertEqual((report["samples"] as? [[String: Any]])?.count, 11)
        XCTAssertEqual(report["cache"] as? String, "first-then-repeated")
    }

    private func report(_ directory: URL, _ name: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent(name + ".json"))) as? [String: Any])
    }
}
