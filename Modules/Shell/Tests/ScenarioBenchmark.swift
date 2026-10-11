import Voxel
import Meshing
import MapsCore
import WorldModel
import Concurrency
import Diagnostics
import Formats
import Assets
import Document
import WorldFiles
import Streaming
@testable import Concurrency
@testable import WorldModel
import XCTest
import Metal
import Darwin
import CryptoKit
import simd
@testable import Shell

@MainActor final class ScenarioBenchmark {
    struct Sample: Codable {
        let milliseconds: Double
        let cpuMilliseconds: Double
        let residentBefore: UInt64?
        let residentAfter: UInt64?
        let footprintAfter: UInt64?
    }
    struct Report: Encodable {
        let format = 1
        let scenario: String
        let fixtureDigest: String
        let units: Int
        let mode: String
        let cache: String
        let absoluteMilliseconds: Double
        let environment: [String:String]
        let work: [String:Int]
        let samples: [Sample]
    }
    private let test: XCTestCase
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

    init(test: XCTestCase) throws {
        self.test = test
        try Self.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        directory = URL(fileURLWithPath: environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-performance")
        mode = DiagnosticMode(rawValue: environment["STRUCTURA_DIAGNOSTICS"] ?? "normal") ?? .normal
        repetitions = min(100,max(1,Int(environment["STRUCTURA_PERFORMANCE_REPETITIONS"] ?? "3") ?? 3))
        extended = environment["STRUCTURA_PERFORMANCE_EXTENDED"] == "1"
        WorkScheduler.shared.configure(mode,profile: DiagnosticLogging.profile)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
    }

    func measure<Value>(_ name: String,fixture: Data,units: Int,cache: String = "warm",budget: Double,viewport: String = "256x160 offscreen",
                        prepare: () async throws -> Void = {},operation: () async throws -> Value,
                        verify: (Value) async throws -> Void,cleanup: () async throws -> Void = {},counters: () async throws -> [String:Int] = { [:] }) async throws {
        let failures = test.testRun?.failureCount ?? 0
        try await prepare()
        let warm = try await operation()
        try await verify(warm); try await cleanup()
        guard test.testRun?.failureCount == failures else { throw WorldError.invalid("Scenario result failed verification") }
        var samples: [Sample] = []
        for _ in 0..<repetitions {
            try await prepare()
            let memory = ProcessMemory.read(),cpu = Self.cpuTime(),started = ProcessInfo.processInfo.systemUptime
            let value = try await operation()
            let elapsed = (ProcessInfo.processInfo.systemUptime-started)*1000,cpuElapsed = Self.cpuTime()-cpu
            let after = ProcessMemory.read()
            try await verify(value)
            try await cleanup()
            XCTAssertLessThanOrEqual(elapsed,budget,"\(name): exceeded the budget for \(units) units")
            samples.append(Sample(milliseconds: elapsed,cpuMilliseconds: cpuElapsed,residentBefore: memory?.residentBytes,
                residentAfter: after?.residentBytes,footprintAfter: after?.footprintBytes))
        }
        guard test.testRun?.failureCount == failures else { throw WorldError.invalid("Scenario result or budget failed verification") }
        let info = ProcessInfo.processInfo
        let environment = ["os":info.operatingSystemVersionString,"machine":Self.systemString("hw.model"),
            "cpu":Self.systemString("machdep.cpu.brand_string"),"gpu":MTLCreateSystemDefaultDevice()?.name ?? "unavailable",
            "processors":String(info.processorCount),"configuration":"Release","viewport":viewport,
            "page_cache":"uncontrolled","thermal_state":String(info.thermalState.rawValue)]
        let report = Report(scenario: name,fixtureDigest: SHA256.hash(data: fixture).map { String(format: "%02x",$0) }.joined(),
            units: units,mode: mode.rawValue,cache: cache,absoluteMilliseconds: budget,environment: environment,work: try await counters(),samples: samples)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(report).write(to: directory.appendingPathComponent(name+".json"),options: .atomic)
    }

    static func cpuTime() -> Double {
        var usage = rusage(); getrusage(RUSAGE_SELF,&usage)
        return Double(usage.ru_utime.tv_sec+usage.ru_stime.tv_sec)*1000+Double(usage.ru_utime.tv_usec+usage.ru_stime.tv_usec)/1000
    }

    private static func systemString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name,nil,&size,nil,0) == 0,size > 0 else { return "unknown" }
        var bytes = [CChar](repeating: 0,count: size)
        guard sysctlbyname(name,&bytes,&size,nil,0) == 0 else { return "unknown" }
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },as: UTF8.self)
    }
}

struct ScenarioFixture {
    let directory: URL
    let value: BlockClipboard
    let data: Data
    let file: URL
    static let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])

    init(size: SIMD3<Int>,entities: [NBT]? = nil) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-scenario-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
        value = BlockClipboard(dataVersion: 3955,size: size,palette: [BlockState(name: "minecraft:stone",properties: [:])],
            indices: [UInt32](repeating: 0,count: size.x*size.y*size.z),objects: [],entities: entities)
        data = try NBTWriter.encode(StructureFormat.root(value,spongeVersion: nil))
        file = directory.appendingPathComponent("fixture.nbt")
        try StructureFormat.write(value,to: file)
    }

    static func surfaceArea(_ vertices: [PreviewVertex]) -> Double {
        stride(from: 0,to: vertices.count,by: 3).reduce(0) { sum,index in
            let points = (index..<(index+3)).map { i in SIMD3(vertices[i].position.x,vertices[i].position.y,vertices[i].position.z) }
            return sum+Double(simd_length(simd_cross(points[1]-points[0],points[2]-points[0])))/2
        }
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }

    func document() async throws -> WorldDocument {
        let source = try StructureSource(file: file),store = WorldStore(world: file,structure: source)
        let document = WorldDocument(world: file,
            bounds: source.bounds,persistence: DocumentPersistence.structure(source)) { try await store.documentSource($0) }
        return document
    }
}
