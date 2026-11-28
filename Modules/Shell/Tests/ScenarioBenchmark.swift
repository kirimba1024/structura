import Assets
import Concurrency
import CryptoKit
import Darwin
import Diagnostics
import Document
import Formats
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class ScenarioBenchmark {
    struct ResourceAllowances: Encodable {
        let cpuMilliseconds: Double
        let residentBytes: UInt64
        let footprintBytes: UInt64
        init(cpuMilliseconds: Double = 0, residentBytes: UInt64 = 0, footprintBytes: UInt64 = 0) {
            self.cpuMilliseconds = cpuMilliseconds
            self.residentBytes = residentBytes
            self.footprintBytes = footprintBytes
        }
    }
    struct Sample: Codable {
        let milliseconds: Double
        let cpuMilliseconds: Double
        let residentBefore: UInt64?
        let residentAfter: UInt64?
        let footprintBefore: UInt64?
        let footprintAfter: UInt64?
        let thermalBefore: Int
        let thermalAfter: Int
    }
    struct RenderControl: Encodable {
        let cameraPosition: [Double]
        let cameraForward: [Float]
        let view: ViewOptions
        let animationTime: Double
        let readyColumns: Int
        let readyObjects: Int
        let pixelSHA256: String
    }
    struct Report: Encodable {
        let format = 2
        let status: String
        let reason: String?
        let runID: String?
        let invocationID: String?
        let sourceSHA256: String?
        let processID: Int32
        let scenario: String
        let fixtureDigest: String
        let units: Int
        let mode: String
        let cache: String
        let absoluteMilliseconds: Double
        let resourceAllowances: ResourceAllowances
        let environment: [String: String]
        let rendering: RenderControl?
        let work: [String: Int]?
        let samples: [Sample]
    }
    private let test: XCTestCase
    private let selectedScenarios: Set<String>
    let directory: URL
    let mode: DiagnosticMode
    let repetitions: Int
    let extended: Bool

    nonisolated static func requireReleaseProfile() throws {
        guard ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE"] == "1" else {
            throw XCTSkip("Run the Release performance profile to measure this scenario")
        }
        #if DEBUG
            throw XCTSkip("Performance gates require Release without a debugger or sanitizers")
        #endif
    }

    convenience init(test: XCTestCase, repetitions: Int? = nil) throws {
        try Self.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        try self.init(
            test: test, directory: URL(fileURLWithPath: environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-performance"),
            mode: DiagnosticMode(rawValue: environment["STRUCTURA_DIAGNOSTICS"] ?? "normal") ?? .normal,
            repetitions: repetitions ?? min(100, max(1, Int(environment["STRUCTURA_PERFORMANCE_REPETITIONS"] ?? "3") ?? 3)),
            extended: environment["STRUCTURA_PERFORMANCE_EXTENDED"] == "1")
    }

    init(test: XCTestCase, directory: URL, mode: DiagnosticMode, repetitions: Int, extended: Bool = false) throws {
        self.test = test
        self.directory = directory
        self.mode = mode
        self.repetitions = repetitions
        self.extended = extended
        let names = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_SCENARIOS"] ?? ""
        selectedScenarios = Set(names.split(separator: ",").map(String.init))
        WorkScheduler.shared.configure(mode, profile: DiagnosticLogging.profile)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func measure<Value>(
        _ name: String, fixture: Data, units: Int, cache: String = "warm", budget: Double, viewport: String = "256x160 offscreen",
        resources: ResourceAllowances = .init(), warmUp: Bool = true, rendering: RenderControl? = nil,
        prepare: () async throws -> Void = {}, operation: () async throws -> Value,
        verify: (Value) async throws -> Void, cleanup: () async throws -> Void = {}, counters: () async throws -> [String: Int] = { [:] }
    ) async throws {
        guard selectedScenarios.isEmpty || selectedScenarios.contains(name) else { return }
        let failures = test.testRun?.failureCount ?? 0
        var samples: [Sample] = []
        do {
            if warmUp {
                try await prepare()
                let warm = try await operation()
                try await verify(warm)
                try await cleanup()
                guard test.testRun?.failureCount == failures else { throw WorldError.invalid("Scenario result failed verification") }
            }
            for _ in 0..<repetitions {
                try await prepare()
                let thermal = ProcessInfo.processInfo.thermalState.rawValue
                let memory = ProcessMemory.read()
                let cpu = Self.cpuTime()
                let started = ProcessInfo.processInfo.systemUptime
                let value = try await operation()
                let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
                let cpuElapsed = Self.cpuTime() - cpu
                let after = ProcessMemory.read()
                let thermalAfter = ProcessInfo.processInfo.thermalState.rawValue
                try await verify(value)
                try await cleanup()
                guard test.testRun?.failureCount == failures else { throw WorldError.invalid("Scenario result failed verification") }
                guard elapsed <= budget else { throw WorldError.invalid("\(name): exceeded \(budget) ms budget for \(units) units (\(elapsed) ms)") }
                samples.append(
                    Sample(
                        milliseconds: elapsed, cpuMilliseconds: cpuElapsed, residentBefore: memory?.residentBytes,
                        residentAfter: after?.residentBytes, footprintBefore: memory?.footprintBytes, footprintAfter: after?.footprintBytes,
                        thermalBefore: thermal, thermalAfter: thermalAfter))
            }
            let work = try await counters()
            try write(
                name, fixture: fixture, units: units, cache: cache, budget: budget, viewport: viewport, resources: resources, status: "complete", reason: nil,
                rendering: rendering, work: work, samples: samples)
        } catch {
            try write(
                name, fixture: fixture, units: units, cache: cache, budget: budget, viewport: viewport, resources: resources, status: "failed",
                reason: error.localizedDescription, rendering: rendering, work: nil, samples: samples)
            throw error
        }
    }

    private func write(
        _ name: String, fixture: Data, units: Int, cache: String, budget: Double, viewport: String, resources: ResourceAllowances, status: String,
        reason: String?, rendering: RenderControl?, work: [String: Int]?, samples: [Sample]
    ) throws {
        let info = ProcessInfo.processInfo
        let device = MTLCreateSystemDefaultDevice()
        var environment = [
            "os": info.operatingSystemVersionString, "machine": Self.systemString("hw.model"),
            "cpu": Self.systemString("machdep.cpu.brand_string"), "gpu": device?.name ?? "unavailable",
            "processors": String(info.processorCount), "configuration": "Release", "viewport": viewport,
            "page_cache": "uncontrolled", "thermal_state": String(info.thermalState.rawValue),
            "metal_capture_active": String(MTLCaptureManager.shared().isCapturing),
            "gpu_device_type": device.map { String(describing: type(of: $0)) } ?? "unavailable",
        ]
        #if DEBUG
            environment["configuration"] = "Debug"
        #endif
        for key in ["MTL_DEBUG_LAYER", "MTL_SHADER_VALIDATION", "MTL_CAPTURE_ENABLED"] { environment[key] = info.environment[key] ?? "unset" }
        let report = Report(
            status: status, reason: reason, runID: info.environment["STRUCTURA_PERFORMANCE_RUN_ID"],
            invocationID: info.environment["STRUCTURA_PERFORMANCE_INVOCATION_ID"], sourceSHA256: info.environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"],
            processID: info.processIdentifier, scenario: name, fixtureDigest: SHA256.hash(data: fixture).map { String(format: "%02x", $0) }.joined(),
            units: units, mode: mode.rawValue, cache: cache, absoluteMilliseconds: budget, resourceAllowances: resources, environment: environment,
            rendering: rendering, work: work, samples: samples)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: directory.appendingPathComponent(name + ".json"), options: .atomic)
    }

    static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
    }

    private static func systemString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "unknown" }
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

struct ScenarioFixture {
    let directory: URL
    let value: BlockClipboard
    let data: Data
    let file: URL
    static let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])

    init(size: SIMD3<Int>, entities: [NBT]? = nil) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-scenario-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [BlockState(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: size.x * size.y * size.z), objects: [], entities: entities)
        data = try NBTWriter.encode(StructureFormat.root(value, spongeVersion: nil))
        file = directory.appendingPathComponent("fixture.nbt")
        try StructureFormat.write(value, to: file)
    }

    static func surfaceArea(_ vertices: [PreviewVertex]) -> Double {
        stride(from: 0, to: vertices.count, by: 3).reduce(0) { sum, index in
            let points = (index..<(index + 3)).map { i in SIMD3(vertices[i].position.x, vertices[i].position.y, vertices[i].position.z) }
            return sum + Double(simd_length(simd_cross(points[1] - points[0], points[2] - points[0]))) / 2
        }
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }

    func document() async throws -> WorldDocument {
        let source = try StructureSource(file: file)
        let store = WorldStore(world: file, structure: source)
        let document = WorldDocument(
            world: file,
            bounds: source.bounds, persistence: DocumentPersistence.structure(source)
        ) { try await store.documentSource($0) }
        return document
    }
}
