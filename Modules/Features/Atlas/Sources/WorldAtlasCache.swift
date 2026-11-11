import AtlasCore
import CryptoKit
import Darwin
import Foundation
import WorldModel

package final class WorldAtlasCache: @unchecked Sendable {
    private static let marker = Data("Structura world atlas cache 1\n".utf8)
    package let root: URL
    private let limit: Int
    private let lock = NSLock()
    private var used: Int
    private let writer: Lease
    private let active: Lease?
    private let activeSource: String?

    package init(root: URL, world: URL, limit: Int, sourceKey: String? = nil, clearing: Bool = false) throws {
        try AtlasPaths.requireOutside(root, world: world)
        guard limit >= 0, sourceKey.map(Self.isSourceKey) ?? true else { throw WorldError.invalid("Invalid atlas cache generation or limit") }
        self.root = URL(fileURLWithPath: root.standardizedFileURL.resolvingSymlinksInPath().path, isDirectory: true)
        self.limit = limit
        activeSource = sourceKey
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if !(try Self.hasOwner(root)) {
            let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
            guard
                try files.allSatisfy({ file in
                    let value = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    return file.lastPathComponent == "atlas.writer" && value.isRegularFile == true && value.fileSize == 0
                })
            else {
                throw WorldError.invalid("The world atlas needs an empty folder for its derived cache")
            }
        }
        guard let writer = try Lease(file: root.appendingPathComponent("atlas.writer"), root: root, operation: LOCK_EX | LOCK_NB) else {
            throw WorldError.invalid("Another process is preparing this atlas cache")
        }
        self.writer = writer
        if !(try Self.hasOwner(root)) {
            try Self.marker.write(to: root.appendingPathComponent("atlas.owner"), options: .atomic)
        }
        active = try sourceKey.map { try Self.lease(root: root, source: $0, creating: true) }
        if let sourceKey {
            let directory = root.appendingPathComponent(sourceKey)
            if !FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                do { try Self.generationMarker(sourceKey).write(to: directory.appendingPathComponent("atlas.owner"), options: .atomic) } catch {
                    try? FileManager.default.removeItem(at: directory)
                    throw error
                }
            }
        }
        used = 0
        if sourceKey != nil { try trim(required: 0) } else if !clearing { used = try Self.size(root) }
    }

    package func reserve(_ bytes: Int, at file: URL) throws {
        try Self.requireChild(file, root: root)
        try lock.withLock {
            guard (0...limit).contains(bytes) else { throw WorldError.invalid("Invalid atlas cache reservation") }
            let old = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            var delta = bytes - old
            if delta > limit - used {
                try trim(required: delta)
                let remaining = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                delta = bytes - remaining
            }
            guard delta <= limit - used else {
                throw WorldError.invalid(
                    "The world atlas cache reached its storage limit while retaining the active overview. Close other documents or clear the derived cache")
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

    package func discard(_ keys: [AtlasTileKey]) throws {
        guard let source = activeSource else { return }
        try lock.withLock {
            for key in keys {
                let file = root.appendingPathComponent(source).appendingPathComponent(key.name + ".atlas")
                try Self.requireChild(file, root: root)
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else { continue }
                guard attributes[.type] as? FileAttributeType == .typeRegular else { throw WorldError.invalid("Atlas cache tiles must be regular files") }
                try FileManager.default.removeItem(at: file)
                used -= attributes[.size] as? Int ?? 0
            }
        }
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
        try lock.withLock { try trim(required: 0) }
    }

    package static func latest(root: URL, world: URL) throws -> WorldAtlasManifest? {
        try AtlasPaths.requireOutside(root, world: world)
        guard try hasOwner(root) else { return nil }
        guard let manifest = try read(root.appendingPathComponent(worldKey(world) + ".json"), root: root),
            manifest.world.standardizedFileURL.resolvingSymlinksInPath().path == world.standardizedFileURL.resolvingSymlinksInPath().path
        else { return nil }
        return manifest
    }

    package static func clear(root: URL, world: URL) throws {
        let cache = try Self(root: root, world: world, limit: Int.max, clearing: true)
        try cache.recoverEmptyGenerations()
        try cache.trim(required: 0, clearing: true)
    }

    private static func generationMarker(_ source: String) -> Data { Data(("Structura atlas generation 1\n" + source + "\n").utf8) }

    private static func hasGenerationMarker(_ directory: URL, source: String) throws -> Bool {
        let file = directory.appendingPathComponent("atlas.owner")
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let expected = generationMarker(source)
        guard attributes[.type] as? FileAttributeType == .typeRegular, attributes[.size] as? Int == expected.count else { return false }
        return try Data(contentsOf: file) == expected
    }

    private func recoverEmptyGenerations() throws {
        try Self.locked(root: root) {
            guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                throw WorldError.invalid("The world atlas cache cannot be measured")
            }
            var inspected = 0
            for case let directory as URL in entries {
                try Task.checkCancellation()
                entries.skipDescendants()
                inspected += 1
                if inspected > 65536 { break }
                let source = directory.lastPathComponent
                let attributes = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard Self.isSourceKey(source), attributes.isDirectory == true, attributes.isSymbolicLink != true,
                    !FileManager.default.fileExists(atPath: root.appendingPathComponent("complete-" + source + ".json").path),
                    try Self.hasGenerationMarker(directory, source: source),
                    let contents = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
                else { continue }
                guard let marker = contents.nextObject() as? URL, marker.lastPathComponent == "atlas.owner", contents.nextObject() == nil else { continue }
                let leaseFile = root.appendingPathComponent("use-" + source + ".lock")
                guard let unused = try Lease(file: leaseFile, root: root, operation: LOCK_EX | LOCK_NB) else { continue }
                try withExtendedLifetime(unused) {
                    try FileManager.default.removeItem(at: directory)
                    try FileManager.default.removeItem(at: leaseFile)
                }
            }
        }
    }

    package static func readLease(root: URL, source: String, world: URL) throws -> Lease? {
        try AtlasPaths.requireOutside(root, world: world)
        guard isSourceKey(source), try hasOwner(root) else { return nil }
        return try lease(root: root, source: source, creating: false)
    }

    private static func lease(root: URL, source: String, creating: Bool) throws -> Lease {
        guard let owner = try Lease(file: root.appendingPathComponent("atlas.owner"), root: root, operation: LOCK_SH) else {
            throw WorldError.invalid("The atlas cache is being updated. Resume preparation or refresh the overview")
        }
        return try withExtendedLifetime(owner) {
            if !creating {
                let directory = root.appendingPathComponent(source)
                let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                    throw WorldError.invalid("The saved atlas generation is unavailable. Refresh the overview")
                }
            }
            guard let lease = try Lease(file: root.appendingPathComponent("use-" + source + ".lock"), root: root, operation: LOCK_SH) else {
                throw WorldError.invalid("The saved atlas generation is being removed")
            }
            return lease
        }
    }

    private struct Generation {
        var bytes = 0
        var paths = Set<URL>()
        var latest = false
        var modified = Date.distantPast
    }

    private func trim(required: Int, clearing: Bool = false) throws {
        try Self.locked(root: root) {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else {
                throw WorldError.invalid("The world atlas cache cannot be measured")
            }
            var generations: [String: Generation] = [:]
            var total = 0
            var count = 0
            for case let file as URL in files {
                try Task.checkCancellation()
                count += 1
                guard count <= 8192 else { throw WorldError.invalid("The world atlas cache contains too many entries. Clear the derived cache") }
                let value = try file.resourceValues(forKeys: keys)
                guard value.isSymbolicLink != true else { throw WorldError.invalid("The world atlas cache contains a symbolic link") }
                let bytes = value.isRegularFile == true ? value.fileSize ?? 0 : 0
                total += bytes
                let path = file.standardizedFileURL.resolvingSymlinksInPath().path
                guard path.hasPrefix(root.path + "/") else { throw WorldError.invalid("The atlas cache entry is outside its derived cache folder") }
                let relative = String(path.dropFirst(root.path.count + 1))
                let first = String(relative.prefix(while: { $0 != "/" }))
                let source: String?
                if Self.isSourceKey(first) {
                    source = first
                } else if !relative.contains("/"), value.isRegularFile == true, first.hasPrefix("complete-"), first.hasSuffix(".json") {
                    source = String(first.dropFirst(9).dropLast(5))
                } else if !relative.contains("/"), value.isRegularFile == true, first.hasPrefix("use-"), first.hasSuffix(".lock") {
                    source = String(first.dropFirst(4).dropLast(5))
                } else if value.isRegularFile == true, first.hasPrefix("world-"), first.hasSuffix(".json"), !relative.contains("/"),
                    Self.isSourceKey(String(first.dropFirst(6).dropLast(5))), let manifest = try Self.read(file, root: root)
                {
                    guard first == Self.worldKey(manifest.world) + ".json" else {
                        throw WorldError.invalid("The atlas cache manifest belongs to another world")
                    }
                    source = manifest.sourceKey
                    generations[manifest.sourceKey, default: Generation()].latest = true
                } else {
                    source = nil
                }
                guard let source, Self.isSourceKey(source) else { continue }
                var generation = generations[source, default: Generation()]
                generation.bytes += bytes
                if !relative.contains("/") { generation.paths.insert(file) }
                if let modified = value.contentModificationDate { generation.modified = max(generation.modified, modified) }
                generations[source] = generation
            }
            for (source, generation) in generations.sorted(by: { ($0.value.modified, $0.key) < ($1.value.modified, $1.key) }) {
                try Task.checkCancellation()
                guard source != activeSource, clearing || !generation.latest || required > limit - total,
                    try Self.ownedGeneration(root: root, source: source)
                else { continue }
                guard let unused = try Lease(file: root.appendingPathComponent("use-" + source + ".lock"), root: root, operation: LOCK_EX | LOCK_NB) else {
                    continue
                }
                try withExtendedLifetime(unused) {
                    for file in generation.paths where file.lastPathComponent != "use-" + source + ".lock" {
                        try FileManager.default.removeItem(at: file)
                    }
                    try FileManager.default.removeItem(at: root.appendingPathComponent("use-" + source + ".lock"))
                    total -= generation.bytes
                }
            }
            used = total
        }
    }

    private static func locked<T>(root: URL, _ body: () throws -> T) throws -> T {
        guard let owner = try Lease(file: root.appendingPathComponent("atlas.owner"), root: root, operation: LOCK_EX) else {
            throw WorldError.invalid("The atlas cache is unavailable")
        }
        return try withExtendedLifetime(owner, body)
    }

    private static func ownedGeneration(root: URL, source: String) throws -> Bool {
        let directory = root.appendingPathComponent(source)
        let complete = root.appendingPathComponent("complete-" + source + ".json")
        if !FileManager.default.fileExists(atPath: directory.path) {
            guard let manifest = try read(complete, root: root) else { return true }
            return manifest.sourceKey == source
        }
        guard try FileManager.default.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else { return false }
        let owned = try hasGenerationMarker(directory, source: source)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            .filter { !owned || $0.lastPathComponent != "atlas.owner" }
        if files.isEmpty { return owned }
        guard files.count <= 2048 else { return false }
        for file in files {
            let value = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard value.isRegularFile == true, value.isSymbolicLink != true,
                file.lastPathComponent.range(of: "^[0-9]+-[0-9]+--?[0-9]+--?[0-9]+\\.atlas$", options: .regularExpression) != nil
            else { return false }
        }
        if let manifest = try read(complete, root: root), manifest.sourceKey == source { return true }
        let file = files.sorted { $0.lastPathComponent < $1.lastPathComponent }[0]
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: (4 << 20) + 1) ?? Data()
        guard bytes.count <= 4 << 20, let tile = try? PropertyListDecoder().decode(AtlasTile.self, from: bytes),
            file.lastPathComponent == tile.key.name + ".atlas", (try? tile.validate(key: tile.key, sourceKey: source)) != nil
        else { return false }
        return true
    }

    private static func isSourceKey(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    package final class Lease: @unchecked Sendable {
        private let descriptor: Int32
        private let file: URL
        fileprivate init?(file: URL, root: URL, operation: Int32) throws {
            try Task.checkCancellation()
            try WorldAtlasCache.requireChild(file, root: root)
            let descriptor = Darwin.open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw WorldError.invalid("The atlas cache cannot be locked") }
            do {
                let deadline = ProcessInfo.processInfo.systemUptime + 1
                while flock(descriptor, operation | LOCK_NB) != 0 {
                    let code = errno
                    guard code == EWOULDBLOCK else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
                    if operation & LOCK_NB != 0 {
                        Darwin.close(descriptor)
                        return nil
                    }
                    try Task.checkCancellation()
                    guard ProcessInfo.processInfo.systemUptime < deadline else {
                        throw WorldError.invalid("The atlas cache is busy. Resume preparation or try again")
                    }
                    usleep(10_000)
                }
                try Task.checkCancellation()
            } catch {
                Darwin.close(descriptor)
                throw error
            }
            self.descriptor = descriptor
            self.file = file.standardizedFileURL.resolvingSymlinksInPath()
        }
        package func protects(root: URL, source: String) -> Bool {
            file.path == root.standardizedFileURL.resolvingSymlinksInPath().appendingPathComponent("use-" + source + ".lock").path
        }
        deinit { Darwin.close(descriptor) }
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
        let resolved = parent.standardizedFileURL.resolvingSymlinksInPath().path
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath().path
        guard resolved == resolvedRoot || resolved.hasPrefix(resolvedRoot + "/")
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
            try Task.checkCancellation()
            let value = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard value.isSymbolicLink != true else { throw WorldError.invalid("The world atlas cache contains a symbolic link") }
            count += 1
            guard count <= 8192 else { throw WorldError.invalid("The world atlas cache contains too many entries. Clear the derived cache") }
            if value.isRegularFile == true { total += value.fileSize ?? 0 }
        }
        return total
    }
}
