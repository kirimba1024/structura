import AtlasCore
import CryptoKit
import Foundation
import WorldModel

package final class WorldAtlasCache: @unchecked Sendable {
    private static let marker = Data("Structura world atlas cache 1\n".utf8)
    package let root: URL
    private let limit: Int
    private let lock = NSLock()
    private var used: Int

    package init(root: URL, world: URL, limit: Int) throws {
        try AtlasPaths.requireOutside(root, world: world)
        self.root = root.standardizedFileURL
        self.limit = limit
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let owned = try Self.hasOwner(root)
        if !owned {
            guard try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else {
                throw WorldError.invalid("The world atlas needs an empty folder for its derived cache")
            }
            try Self.marker.write(to: root.appendingPathComponent("atlas.owner"), options: .atomic)
        }
        used = try Self.size(root)
    }

    package func reserve(_ bytes: Int, at file: URL) throws {
        try Self.requireChild(file, root: root)
        try lock.withLock {
            let old = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            let delta = bytes - old
            guard bytes >= 0, delta <= limit - used else {
                throw WorldError.invalid("The world atlas cache reached its storage limit. Clear the derived atlas cache and refresh")
            }
            used += delta
        }
    }

    package func completed(sourceKey: String) throws -> WorldAtlasManifest? {
        guard sourceKey.count == 64, sourceKey.allSatisfy(\.isHexDigit) else { return nil }
        guard let manifest = try Self.read(root.appendingPathComponent("complete-" + sourceKey + ".json"), root: root) else { return nil }
        guard manifest.sourceKey == sourceKey else { throw WorldError.invalid("The atlas cache manifest belongs to another source") }
        return manifest
    }

    package func save(_ manifest: WorldAtlasManifest) throws {
        try manifest.validate()
        let data = try JSONEncoder().encode(manifest)
        for file in [
            root.appendingPathComponent("complete-" + manifest.sourceKey + ".json"), root.appendingPathComponent(Self.worldKey(manifest.world) + ".json"),
        ] {
            try reserve(data.count, at: file)
            try data.write(to: file, options: .atomic)
        }
    }

    package static func latest(root: URL, world: URL) throws -> WorldAtlasManifest? {
        try AtlasPaths.requireOutside(root, world: world)
        guard try hasOwner(root) else { return nil }
        guard let manifest = try read(root.appendingPathComponent(worldKey(world) + ".json"), root: root),
            manifest.world.resolvingSymlinksInPath() == world.resolvingSymlinksInPath()
        else { return nil }
        return manifest
    }

    package static func clear(root: URL, world: URL) throws {
        _ = try Self(root: root, world: world, limit: Int.max)
        for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey])
        where file.lastPathComponent != "atlas.owner" {
            guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw WorldError.invalid("A symbolic link is not a derived atlas cache entry")
            }
            try FileManager.default.removeItem(at: file)
        }
    }

    private static func hasOwner(_ root: URL) throws -> Bool {
        let file = root.appendingPathComponent("atlas.owner")
        try requireChild(file, root: root)
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: marker.count + 1) ?? Data()
        guard data == marker else { throw WorldError.invalid("This folder is not a Structura atlas cache") }
        return true
    }

    private static func read(_ file: URL, root: URL) throws -> WorldAtlasManifest? {
        try requireChild(file, root: root)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: (2 << 20) + 1) ?? Data()
        guard data.count <= 2 << 20 else { throw WorldError.invalid("The world atlas manifest exceeds its read limit") }
        let manifest = try JSONDecoder().decode(WorldAtlasManifest.self, from: data)
        try manifest.validate()
        return manifest
    }

    private static func requireChild(_ file: URL, root: URL) throws {
        let parent = file.deletingLastPathComponent()
        let normalized = parent.standardizedFileURL.appendingPathComponent(file.lastPathComponent)
        let resolved = parent.resolvingSymlinksInPath().path
        let resolvedRoot = root.resolvingSymlinksInPath().path
        guard normalized.path.hasPrefix(root.standardizedFileURL.path + "/"),
            resolved == resolvedRoot || resolved.hasPrefix(resolvedRoot + "/")
        else {
            throw WorldError.invalid("Atlas cache entries must stay inside their derived cache folder")
        }
        if let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) {
            let type = attributes[.type] as? FileAttributeType
            guard type != .typeSymbolicLink else { throw WorldError.invalid("Atlas cache entries cannot be symbolic links") }
            guard type == .typeRegular else { throw WorldError.invalid("Atlas cache entries must be regular files") }
        }
    }

    private static func worldKey(_ world: URL) -> String {
        "world-" + SHA256.hash(data: Data(world.resolvingSymlinksInPath().path.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func size(_ root: URL) throws -> Int {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else {
            throw WorldError.invalid("The world atlas cache cannot be measured")
        }
        var total = 0
        var count = 0
        for case let file as URL in files {
            let value = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard value.isSymbolicLink != true else { throw WorldError.invalid("The world atlas cache contains a symbolic link") }
            count += 1
            guard count <= 8192 else { throw WorldError.invalid("The world atlas cache contains too many entries. Clear the derived cache") }
            if value.isRegularFile == true { total += value.fileSize ?? 0 }
        }
        return total
    }
}
