import CryptoKit
import Darwin
import FileIO
import Formats
import Foundation
import JigsawCore
import WorldFiles
import WorldModel

package struct JigsawRuntimeConfiguration: Sendable {
    package enum Mode: String, CaseIterable, Codable, Sendable { case assembly, natural, terrainCopy }
    package var java: URL
    package var server: URL
    package var eula: URL
    package var mode: Mode = .assembly
    package var sourceWorld: URL?
    package var seed: Int64 = 1
    package var point = BlockPosition(x: 0, y: 80, z: 0)
    package var heapMiB = 1024
    package var timeout: Double = 180
    package init(java: URL, server: URL, eula: URL) {
        self.java = java
        self.server = server
        self.eula = eula
    }
}

package struct JigsawRuntimeResult: Codable, Sendable {
    package let directory: URL
    package let world: URL
    package let mode: JigsawRuntimeConfiguration.Mode
    package let point: BlockPosition
    package let seed: Int64
    package let elapsed: Double
    package let chunks: Int
    package let pieces: [String]
    package let projectSHA256: String
    package let serverSHA256: String
    package let javaVersion: String
    package let warnings: [String]
}

package enum JigsawRuntime {
    package static func validateServer(_ file: URL) throws -> String {
        try JigsawProfile.validate()
        let bytes = try BoundedFile.read(file, limit: 128 << 20, reason: "The server JAR exceeds 128 MiB")
        let archive = try ZipArchive(data: bytes)
        let manifest = try archive.read("META-INF/MANIFEST.MF", limit: 64 << 10).map { String(decoding: $0, as: UTF8.self) }
        let versions = try archive.read("META-INF/versions.list", limit: 64 << 10).map { String(decoding: $0, as: UTF8.self) }
        guard manifest?.split(whereSeparator: \.isNewline).contains("Main-Class: net.minecraft.bundler.Main") == true,
            let rows = versions?.split(whereSeparator: \.isNewline), rows.count == 1
        else { throw WorldError.invalid("Choose the official bundled Minecraft 1.21.1 server JAR; clients and installers are unsupported") }
        let fields = rows[0].split(separator: "\t")
        guard fields.count == 3, fields[1] == JigsawProfile.minecraft, archive.entries["META-INF/versions/" + fields[2]] != nil else {
            throw WorldError.invalid("The bundled server is not Minecraft 1.21.1")
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    package static func acceptedEula(_ file: URL) throws -> Data {
        let bytes = try BoundedFile.read(file, limit: 64 << 10, reason: "EULA file exceeds 64 KiB")
        let values = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { return nil }
            let fields = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return fields.first == "eula" ? fields.last : nil
        }
        guard values == ["true"] else {
            throw WorldError.invalid("Choose your accepted eula.txt containing eula=true. Structura does not accept the EULA for you.")
        }
        return bytes
    }

    package static func run(
        _ project: JigsawProject, configuration: JigsawRuntimeConfiguration, destination: URL? = nil,
        check: @escaping @Sendable () throws -> Void = {}, progress: @escaping @Sendable (String) -> Void = { _ in }
    ) throws -> JigsawRuntimeResult {
        let config = configuration
        guard (512...2048).contains(config.heapMiB), (30...600).contains(config.timeout), abs(Double(config.point.x)) <= 29_990_000,
            abs(Double(config.point.z)) <= 29_990_000, (-64...319).contains(config.point.y), FileManager.default.isExecutableFile(atPath: config.java.path)
        else { throw WorldError.invalid("Invalid Java executable, position, heap or timeout") }
        if config.mode == .terrainCopy && config.sourceWorld == nil { throw WorldError.invalid("Choose a source world to copy for the terrain test") }
        if config.mode == .natural && project.generation.naturalPlacement == false {
            throw WorldError.invalid("Enable natural placement before testing natural generation")
        }
        try check()
        progress("Checking the local runtime")
        let serverHash = try validateServer(config.server)
        let eula = try acceptedEula(config.eula)
        let projectData = try JigsawProjectFiles.encode(project, check: check)
        let projectHash = SHA256.hash(data: projectData).map { String(format: "%02x", $0) }.joined()
        let directory = destination ?? FileManager.default.temporaryDirectory.appendingPathComponent("Structura/JigsawTests/" + UUID().uuidString)
        try JigsawProjectFiles.requireOutsideWorld(directory)
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw WorldError.invalid("The runtime output must be a new directory") }
        try DurableFile.createDirectory(directory)
        let world = directory.appendingPathComponent("world")
        var console: JigsawConsole?
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let javaVersion = try version(config.java, directory: directory, check: check)
            let javaPrefix = "version \"\(JigsawProfile.javaMajor)"
            guard javaVersion.contains(javaPrefix + ".") || javaVersion.contains(javaPrefix + "\"") else {
                throw WorldError.invalid("This profile requires Java 21; choose its bin/java executable")
            }
            try DurableFile.write(projectData, to: directory.appendingPathComponent("Project.structurajigsaw"))
            let pack = directory.appendingPathComponent("pack")
            _ = try JigsawProjectFiles.export(project, to: pack, check: check)
            if config.mode == .terrainCopy, let source = config.sourceWorld {
                progress("Copying and verifying the read-only source world")
                let manifest = try JigsawWorldCopy.copy(source, to: world, check: check)
                try DurableFile.write(JSONEncoder().encode(manifest), to: directory.appendingPathComponent("source-sha256.json"))
                try enablePackInCopy(world)
            } else {
                try DurableFile.createDirectory(world)
            }
            let packs = world.appendingPathComponent("datapacks")
            try DurableFile.createDirectory(packs)
            try FileManager.default.moveItem(at: pack, to: packs.appendingPathComponent("structura_jigsaw_test"))
            try DurableFile.write(eula, to: directory.appendingPathComponent("eula.txt"))
            let properties = """
                level-name=world
                level-seed=\(config.seed)
                level-type=minecraft:normal
                generate-structures=true
                initial-enabled-packs=vanilla,file/structura_jigsaw_test
                server-ip=127.0.0.1
                server-port=0
                online-mode=false
                enforce-secure-profile=false
                enable-query=false
                enable-rcon=false
                max-players=1
                view-distance=2
                simulation-distance=2
                spawn-protection=0
                max-tick-time=60000
                sync-chunk-writes=true
                motd=Structura isolated jigsaw test
                """ + "\n"
            try DurableFile.write(Data(properties.utf8), to: directory.appendingPathComponent("server.properties"))
            let process = try JigsawConsole(
                java: config.java, jar: config.server, directory: directory, heap: config.heapMiB, timeout: config.timeout, check: check, progress: progress)
            console = process
            try process.start()
            for command in [
                "gamerule doMobSpawning false", "gamerule doWeatherCycle false", "gamerule randomTickSpeed 0", "gamerule spawnChunkRadius 0", "time set day",
                "weather clear",
            ] { try process.send(command) }
            var point = config.point
            if config.mode == .natural {
                progress("Locating a naturally generated structure")
                let barrier = "STRUCTURA_LOCATED_" + UUID().uuidString
                try process.send("execute positioned \(point.x) \(point.y) \(point.z) run locate structure " + (try JigsawID.canonical(project.id)))
                try process.send("say " + barrier)
                try process.wait("Locating the structure") { $0.contains(barrier) }
                let pattern = #"\[(-?\d+), ~, (-?\d+)\]"#
                let expression = try NSRegularExpression(pattern: pattern)
                let text = process.transcript as NSString
                guard let match = expression.matches(in: process.transcript, range: NSRange(location: 0, length: text.length)).last,
                    let x = Int(text.substring(with: match.range(at: 1))), let z = Int(text.substring(with: match.range(at: 2)))
                else { throw WorldError.invalid("Minecraft found no suitable structure near the requested position; this is not a placement success") }
                point = BlockPosition(x: x, y: point.y, z: z)
            }
            let radius = min(10, Int(ceil(Double(project.generation.maximumDistance) / 16)) + 2)
            let columns = try process.load(center: point, radius: radius)
            if config.mode != .natural {
                let marker = "STRUCTURA_PLACED_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
                try process.send(
                    "execute store success storage structura:test placed int 1 run place structure \(try JigsawID.canonical(project.id)) \(point.x) \(point.y) \(point.z)"
                )
                try process.send("execute if data storage structura:test {placed:1} run say " + marker + "_OK")
                try process.send("execute unless data storage structura:test {placed:1} run say " + marker + "_FAIL")
                try process.wait("Assembling the structure") { $0.contains(marker + "_OK") || $0.contains(marker + "_FAIL") }
                guard process.transcript.contains(marker + "_OK") else {
                    throw WorldError.invalid("Minecraft could not place this jigsaw structure. See " + process.log.path)
                }
            }
            try process.finish()
            let pieces = try inspect(world, project: project, columns: columns, natural: config.mode == .natural, destination: directory, check: check)
            let warnings = process.transcript.split(separator: "\n").filter { $0.contains("/WARN]") }.prefix(128).map(String.init)
            let result = JigsawRuntimeResult(
                directory: directory, world: world, mode: config.mode, point: point, seed: config.seed,
                elapsed: ProcessInfo.processInfo.systemUptime - started, chunks: columns.count, pieces: pieces,
                projectSHA256: projectHash, serverSHA256: serverHash, javaVersion: javaVersion, warnings: warnings)
            try DurableFile.write(JSONEncoder().encode(result), to: directory.appendingPathComponent("result.json"))
            process.stop()
            progress("Minecraft test saved and stopped")
            return result
        } catch {
            console?.stop()
            try? console?.record(status: error is CancellationError ? "cancelled" : "failed")
            let value = [
                "status": error is CancellationError ? "cancelled" : "failed", "reason": error.localizedDescription, "directory": directory.path,
                "project_sha256": projectHash, "server_sha256": serverHash,
            ]
            try? DurableFile.write(JSONEncoder().encode(value), to: directory.appendingPathComponent("result.json"))
            if error is CancellationError { throw CancellationError() }
            throw WorldError.invalid(error.localizedDescription + "\nTest files: " + directory.path)
        }
    }

    private static func version(_ java: URL, directory: URL, check: () throws -> Void) throws -> String {
        let file = directory.appendingPathComponent("java-version.log")
        try DurableFile.write(Data(), to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = java
        process.arguments = ["-version"]
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        defer {
            if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while process.isRunning {
            try check()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw WorldError.invalid("Java version check timed out") }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard process.terminationStatus == 0 else { throw WorldError.invalid("Java version check failed") }
        return String(decoding: try BoundedFile.read(file, limit: 64 << 10, reason: "Java version output exceeds 64 KiB"), as: UTF8.self)
    }

    private static func enablePackInCopy(_ world: URL) throws {
        let file = world.appendingPathComponent("level.dat")
        guard case .compound(var root) = try WorldMetadata.read(file), case .compound(var data)? = root["Data"] else {
            throw WorldError.invalid("The copied world has no Data compound")
        }
        var packs: [String: NBT] = [:]
        if case .compound(let fields)? = data["DataPacks"] { packs = fields }
        let name = NBT.string("file/structura_jigsaw_test")
        var enabled = packs["Enabled"]?.items ?? [.string("vanilla")]
        if !enabled.contains(name) { enabled.append(name) }
        packs["Enabled"] = .list(type: 8, enabled)
        packs["Disabled"] = .list(type: 8, (packs["Disabled"]?.items ?? []).filter { $0 != name })
        data["DataPacks"] = .compound(packs)
        root["Data"] = .compound(data)
        try DurableFile.write(Deflater.encode(NBTWriter.encode(.compound(root)), gzip: true), to: file)
    }

    private static func inspect(_ world: URL, project: JigsawProject, columns: [ColumnAddress], natural: Bool, destination: URL, check: () throws -> Void)
        throws -> [String]
    {
        let reader = AnvilReader(world: world)
        var starts: [NBT] = []
        for column in columns {
            try check()
            guard let source = try reader.source(column) else { throw WorldError.invalid("A tested chunk is missing from the saved world") }
            var nbt = NBTReader(try AnvilReader.payload(source))
            let root = try nbt.read()
            guard root["Status"]?.text == "minecraft:full" else { throw WorldError.invalid("A tested chunk was not fully generated") }
            if let start = root["structures"]?["starts"]?[project.id], start["id"]?.text == project.id { starts.append(start) }
        }
        if natural && starts.isEmpty { throw WorldError.invalid("No natural structure start was saved in the located test area") }
        let structure = NBT.compound(["starts": .list(type: 10, starts)])
        try DurableFile.write(NBTWriter.encode(structure), to: destination.appendingPathComponent("structure-starts.nbt"))
        return starts.flatMap { $0["Children"]?.items ?? [] }.compactMap { $0["pool_element"]?["location"]?.text }
    }
}
