import CryptoKit
import Darwin
import FileIO
import Formats
import Foundation
import WorldModel

package enum JigsawProjectFiles {
    package static let projectLimit = 96 << 20

    package static func encode(_ project: JigsawProject, check: () throws -> Void = {}) throws -> Data {
        let verified = try project.verified(check: check)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(verified)
        guard data.count <= projectLimit else { throw WorldError.invalid("The project exceeds 96 MiB") }
        return data
    }

    package static func read(_ file: URL, check: () throws -> Void = {}) throws -> (JigsawProject, Data) {
        let data = try BoundedFile.read(file, limit: projectLimit, reason: "Jigsaw project exceeds 96 MiB")
        let value = try JSONDecoder().decode(JigsawProject.self, from: data).verified(check: check)
        return (value, Data(SHA256.hash(data: data)))
    }

    package static func save(_ project: JigsawProject, to file: URL, expected: Data?, check: () throws -> Void = {}) throws -> Data {
        try requireOutsideWorld(file)
        guard file.pathExtension == "structurajigsaw" else { throw WorldError.invalid("Choose a .structurajigsaw project file") }
        let data = try encode(project, check: check)
        try check()
        guard try DurableFile.digest(file) == expected else {
            throw WorldError.invalid("The project file changed outside Structura; reopen it or choose a new path")
        }
        try DurableFile.write(data, to: file)
        return Data(SHA256.hash(data: data))
    }

    package static func export(_ project: JigsawProject, to destination: URL, modResources: Bool = false, check: () throws -> Void = {}) throws -> [String] {
        try requireOutsideWorld(destination)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw WorldError.invalid("Choose a new export directory; existing files are kept")
        }
        let resources = try project.resources(check: check)
        guard resources.count <= 2048, resources.values.reduce(0, { $0 + $1.count }) <= 96 << 20 else {
            throw WorldError.invalid("Export exceeds its file or byte budget")
        }
        let parent = destination.deletingLastPathComponent()
        try DurableFile.createDirectory(parent)
        let stage = parent.appendingPathComponent(".structura-jigsaw-\(getpid())-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        var written: [String] = []
        var hashes: [String: JigsawJSON] = [:]
        for (name, bytes) in resources.sorted(by: { $0.key < $1.key }) {
            try check()
            try validateRelativePath(name)
            if modResources && name == "pack.mcmeta" { continue }
            let relative = modResources ? "src/main/resources/" + name : name
            try DurableFile.write(bytes, to: stage.appendingPathComponent(relative))
            written.append(relative)
            hashes[relative] = .string(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        }
        let manifest = JigsawJSON.object([
            "minecraft": .string(JigsawProfile.minecraft), "data_version": .integer(JigsawProfile.dataVersion),
            "project": .string(try JigsawID.canonical(project.id)),
            "target": .string(modResources ? "mod_resources" : "datapack"), "runtime_validated": .bool(false),
            "files": .object(hashes),
        ])
        try DurableFile.write(manifest.data(), to: stage.appendingPathComponent("structura-export.json"))
        try check()
        guard renameatx_np(AT_FDCWD, stage.path, AT_FDCWD, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw WorldError.invalid("Unable to publish the export directory; the destination may already exist")
        }
        try DurableFile.synchronize(parent, directory: true)
        return written + ["structura-export.json"]
    }

    package static func validateRelativePath(_ path: String) throws {
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"), !path.contains("\0"), path.utf8.count <= 1024,
            pieces.count <= 32, pieces.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw WorldError.invalid("Unsafe resource path: " + path) }
    }

    package static func editingFile(_ part: JigsawPart) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Structura/Jigsaw/" + UUID().uuidString)
        let name = part.id.split(separator: ":").last?.split(separator: "/").last.map(String.init) ?? "Part"
        let file = directory.appendingPathComponent(name + ".nbt")
        try DurableFile.write(part.template, to: file)
        return file
    }

    package static func removeEditingFile(_ file: URL) throws {
        let parent = file.deletingLastPathComponent().resolvingSymlinksInPath()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Structura/Jigsaw").resolvingSymlinksInPath()
        guard parent.deletingLastPathComponent() == root, UUID(uuidString: parent.lastPathComponent) != nil, file.pathExtension == "nbt" else { return }
        try FileManager.default.removeItem(at: parent)
    }

    package static func requireOutsideWorld(_ path: URL) throws {
        var parent = path.standardizedFileURL
        while !FileManager.default.fileExists(atPath: parent.path), parent.path != "/" { parent.deleteLastPathComponent() }
        parent = parent.resolvingSymlinksInPath()
        while parent.path != "/" {
            if FileManager.default.fileExists(atPath: parent.appendingPathComponent("level.dat").path) {
                throw WorldError.invalid("Jigsaw project and export files must be outside Minecraft worlds")
            }
            parent.deleteLastPathComponent()
        }
    }
}
