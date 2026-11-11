import Assets
import AtlasCore
import Darwin
import Diagnostics
import Foundation
import WorldModel

private struct AtlasOptions: Sendable {
    let command: String
    let world: URL
    let output: URL
    let cache: URL
    let client: URL
    let level: Int
    let side: Int
    let workers: Int
    let samples: Int
    let limit: Int?
    let inputFingerprint: String
    let reuse: Bool

    init(_ arguments: [String]) throws {
        guard let command = arguments.first, ["build", "quality"].contains(command) else {
            throw WorldError.invalid(
                "Usage: structura-atlas-prototype build|quality --world PATH --output NEW_PATH --input-sha256 SHA [--client JAR] [--cache PATH] [--level 2] [--tile-size 256] [--workers 2] [--samples 16] [--limit N] [--reuse-cache]"
            )
        }
        var values: [String: String] = [:]
        var index = 1
        var reuse = false
        let allowed: Set<String> = [
            "--world", "--output", "--cache", "--client", "--level", "--tile-size", "--workers", "--samples", "--limit", "--input-sha256",
        ]
        while index < arguments.count {
            let key = arguments[index]
            if key == "--reuse-cache", !reuse {
                reuse = true
                index += 1
                continue
            }
            guard allowed.contains(key), values[key] == nil, index + 1 < arguments.count else {
                throw WorldError.invalid("Invalid or duplicate atlas argument: " + key)
            }
            values[key] = arguments[index + 1]
            index += 2
        }
        guard let world = values["--world"], let output = values["--output"], let fingerprint = values["--input-sha256"],
            fingerprint.count == 64, fingerprint.allSatisfy({ $0.isHexDigit })
        else {
            throw WorldError.invalid("Atlas requires world, a new output directory and an externally verified input SHA-256")
        }
        self.command = command
        self.world = URL(fileURLWithPath: world).standardizedFileURL
        self.output = URL(fileURLWithPath: output).standardizedFileURL
        cache = URL(fileURLWithPath: values["--cache"] ?? self.output.appendingPathComponent("cache").path)
        guard let client = values["--client"].map({ URL(fileURLWithPath: $0) }) ?? MinecraftClient.automatic() else {
            throw WorldError.invalid(MinecraftClient.missing)
        }
        self.client = client
        func integer(_ name: String, _ fallback: Int) throws -> Int {
            guard let text = values[name] else { return fallback }
            guard let number = Int(text) else { throw WorldError.invalid("Invalid atlas integer: " + name) }
            return number
        }
        level = try integer("--level", 2)
        side = try integer("--tile-size", 256)
        workers = try integer("--workers", 2)
        samples = try integer("--samples", 16)
        limit = try values["--limit"].map { _ in try integer("--limit", 0) }
        guard (1...4).contains(workers), (1...64).contains(samples), limit.map({ $0 > 0 }) ?? true else { throw WorldError.invalid("Invalid atlas limits") }
        _ = try AtlasTileKey(x: 0, z: 0, level: level, side: side)
        inputFingerprint = fingerprint
        self.reuse = reuse
        try AtlasPaths.requireOutside(self.output, world: self.world)
        try AtlasPaths.requireOutside(cache, world: self.world)
        guard !FileManager.default.fileExists(atPath: self.output.path) else { throw WorldError.invalid("Atlas output directory must be new") }
    }
}

@main struct AtlasMain {
    static func main() async {
        do {
            let options = try AtlasOptions(Array(CommandLine.arguments.dropFirst()))
            try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
            var before = rusage()
            getrusage(RUSAGE_SELF, &before)
            let started = ProcessInfo.processInfo.systemUptime
            let task = Task {
                await ProcessMemory.observing(every: .milliseconds(50)) { try await run(options) }
            }
            signal(SIGTERM, SIG_IGN)
            signal(SIGINT, SIG_IGN)
            let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
            let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
            term.setEventHandler { @Sendable in task.cancel() }
            interrupt.setEventHandler { @Sendable in task.cancel() }
            term.resume()
            interrupt.resume()
            let (result, memory) = await task.value
            term.cancel()
            interrupt.cancel()
            var after = rusage()
            getrusage(RUSAGE_SELF, &after)
            var report: [String: Any]
            switch result {
            case .success(let data): report = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            case .failure(let error): report = ["status": error is CancellationError ? "cancelled" : "failed", "error": error.localizedDescription]
            }
            func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
            report["elapsed_seconds"] = ProcessInfo.processInfo.systemUptime - started
            report["cpu_user_seconds"] = seconds(after.ru_utime) - seconds(before.ru_utime)
            report["cpu_system_seconds"] = seconds(after.ru_stime) - seconds(before.ru_stime)
            report["lifetime_peak_rss_bytes"] = after.ru_maxrss
            report["memory"] = memory.fields
            report["pid"] = ProcessInfo.processInfo.processIdentifier
            report["input_sha256"] = options.inputFingerprint
            report["input_validation"] = "Externally verified read-only source manifest; the runner must compare the same manifest after execution."
            report["configuration"] = [
                "level": options.level, "tile_side": options.side, "workers": options.workers, "limit": options.limit as Any? ?? NSNull(),
                "reuse_cache": options.reuse,
            ]
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: options.output.appendingPathComponent("result.json"), options: .atomic)
            print(String(decoding: data, as: UTF8.self))
            if case .failure(let error) = result { exit(error is CancellationError ? 130 : 1) }
        } catch {
            FileHandle.standardError.write(Data(("Error: " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func run(_ options: AtlasOptions) async throws -> Data {
        let started = ProcessInfo.processInfo.systemUptime
        let materials = try MaterialLibrary.load(from: options.client, progress: { _ in try Task.checkCancellation() })
        let resources = ProcessInfo.processInfo.systemUptime - started
        let resourcesMemory = ProcessMemory.read()?.fields
        let at = ProcessInfo.processInfo.systemUptime
        let catalog = try AtlasCatalog.read(world: options.world, level: options.level, side: options.side, check: { try Task.checkCancellation() })
        let index = ProcessInfo.processInfo.systemUptime - at
        var report: [String: Any] = [
            "status": "completed", "resources_seconds": resources, "catalog_seconds": index,
            "world": options.world.path, "client": options.client.path, "client_resource_issues": materials.resourceIssues,
            "memory_after_resources": resourcesMemory as Any? ?? NSNull(), "thermal_state_after_resources": ProcessInfo.processInfo.thermalState.rawValue,
            "regions": catalog.regions, "empty_regions": catalog.emptyRegions, "catalog_columns": catalog.columns,
            "bounds": catalog.bounds, "catalog_issues": try object(catalog.issues),
            "scope": "Independent CPU headless prototype. No application, window, Metal renderer or writes to the source world.",
        ]
        if options.command == "quality" {
            let sourceKey = AtlasBuilder.sourceKey(inputFingerprint: options.inputFingerprint, materials: materials, limit: nil)
            let store = try AtlasTileStore(directory: options.cache, sourceKey: sourceKey, world: options.world)
            let samples = try AtlasQuality.run(
                world: options.world, catalog: catalog, materials: materials, store: store, output: options.output, count: options.samples)
            report["quality_samples"] = try object(samples)
            report["quality_reference"] =
                "Whole-column TerrainMesher and OrthographicRaster, independent of the atlas ray-stack cache. Local column only, no entity or block-entity objects."
        } else {
            let sourceKey = AtlasBuilder.sourceKey(inputFingerprint: options.inputFingerprint, materials: materials, limit: options.limit)
            let store = try AtlasTileStore(directory: options.cache, sourceKey: sourceKey, world: options.world)
            let result = try await AtlasBuilder.build(
                world: options.world, catalog: catalog, materials: materials, store: store,
                workers: options.workers, reuse: options.reuse, limit: options.limit,
                progress: { done, total in
                    FileHandle.standardError.write(Data("Atlas tiles \(done)/\(total)\n".utf8))
                })
            report["build"] = try object(result)
            report["memory_after_build"] = ProcessMemory.read()?.fields as Any? ?? NSNull()
            report["first_terrain_from_start_seconds"] = result.firstTerrainSeconds.map { resources + index + $0 } as Any? ?? NSNull()
            report["overview_ready_from_start_seconds"] = ProcessInfo.processInfo.systemUptime - started
            let artifactStart = ProcessInfo.processInfo.systemUptime
            report["artifacts"] = try AtlasImages.overview(catalog: catalog, result: result, store: store, output: options.output)
            report["artifact_seconds"] = ProcessInfo.processInfo.systemUptime - artifactStart
            report["cache_directory"] = store.directory.path
        }
        return try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
    }

    private static func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
}
