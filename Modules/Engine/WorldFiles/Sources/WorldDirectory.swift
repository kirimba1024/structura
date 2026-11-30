import Foundation
import Voxel
import WorldModel

package struct WorldDimension: Identifiable, Sendable, Equatable {
    package let id: String
    package let storage: URL
    package var name: String {
        switch id {
        case "minecraft:overworld": "Overworld"
        case "minecraft:the_nether": "Nether"
        case "minecraft:the_end": "The End"
        default: id
        }
    }
    package init(id: String, storage: URL) {
        self.id = id
        self.storage = storage
    }
}

package struct WorldDirectory: Sendable {
    package let root: URL
    package let dimension: WorldDimension
    package let relativePath: String

    package var profileRoot: URL {
        guard let split = Self.splitDimension(root), dimension.id == split.id else { return root }
        let name = String(root.lastPathComponent.dropLast(split.suffix.count))
        let base = root.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        guard Self.hasLevelFile(base),
            Self.isDirectory(base.appendingPathComponent("region")) || Self.isDirectory(base.appendingPathComponent("dimensions/minecraft/overworld/region"))
        else { return root }
        return base
    }

    package var resolvedProfileRoot: URL {
        URL(fileURLWithPath: profileRoot.resolvingSymlinksInPath().standardizedFileURL.path, isDirectory: true)
    }

    package var usesDimensionFolders: Bool {
        ["overworld", "the_nether", "the_end"].contains { Self.isDirectory(root.appendingPathComponent("dimensions/minecraft/" + $0)) }
    }

    package init(_ input: URL) throws {
        var storage = Self.resolvingLevelFile(input).standardizedFileURL
        var candidate = storage
        while true {
            if Self.hasLevelFile(candidate) {
                if storage == candidate {
                    let modern = candidate.appendingPathComponent("dimensions/minecraft/overworld")
                    if let split = Self.splitDimension(candidate) {
                        storage = candidate.appendingPathComponent(split.folder, isDirectory: true)
                    } else if Self.isDirectory(modern) {
                        guard !Self.isDirectory(candidate.appendingPathComponent("region")) else {
                            throw WorldError.invalid("Both world layouts contain the Overworld; opening is ambiguous")
                        }
                        storage = modern
                    }
                }
                let relative = storage.path == candidate.path ? "" : String(storage.path.dropFirst(candidate.path.count + 1))
                let id: String
                switch relative {
                case "": id = "minecraft:overworld"
                case "DIM-1": id = "minecraft:the_nether"
                case "DIM1": id = "minecraft:the_end"
                default:
                    let parts = relative.split(separator: "/")
                    guard parts.count >= 3, parts[0] == "dimensions" else { throw WorldError.invalid("Choose a world or a dimension folder") }
                    id = String(parts[1]) + ":" + parts.dropFirst(2).joined(separator: "/")
                }
                root = candidate
                relativePath = relative
                dimension = WorldDimension(id: id, storage: storage)
                return
            }
            let parent = candidate.deletingLastPathComponent().standardizedFileURL
            if parent.path == candidate.path { break }
            candidate = parent
        }
        throw WorldError.invalid("The world has no level.dat")
    }

    package func dimensions() throws -> [WorldDimension] {
        let base = profileRoot
        var values = Self.storedDimensions(base)
        if Self.splitDimension(base) == nil {
            for split in Self.splitDimensions {
                let sibling = base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + split.suffix, isDirectory: true)
                guard Self.hasLevelFile(sibling), Self.splitDimension(sibling)?.id == split.id
                else { continue }
                let storage = sibling.appendingPathComponent(split.folder, isDirectory: true)
                if Self.isDirectory(storage.appendingPathComponent("region")) { values.append(WorldDimension(id: split.id, storage: storage)) }
            }
        }
        var identities = Set<String>()
        for value in values {
            guard identities.insert(value.id).inserted else {
                throw WorldError.invalid("Both world layouts contain \(value.name); opening is ambiguous")
            }
        }
        return values.sorted { $0.name < $1.name }
    }

    private static let splitDimensions = [
        (suffix: "_nether", folder: "DIM-1", id: "minecraft:the_nether"),
        (suffix: "_the_end", folder: "DIM1", id: "minecraft:the_end"),
    ]

    private static func splitDimension(_ root: URL) -> (suffix: String, folder: String, id: String)? {
        guard !isDirectory(root.appendingPathComponent("region")), !isDirectory(root.appendingPathComponent("dimensions/minecraft/overworld")) else {
            return nil
        }
        return splitDimensions.first {
            root.lastPathComponent.hasSuffix($0.suffix) && root.lastPathComponent.count > $0.suffix.count && isDirectory(root.appendingPathComponent($0.folder))
        }
    }

    private static func storedDimensions(_ root: URL) -> [WorldDimension] {
        let manager = FileManager.default
        var values = [
            WorldDimension(id: "minecraft:overworld", storage: root), WorldDimension(id: "minecraft:the_nether", storage: root.appendingPathComponent("DIM-1")),
            WorldDimension(id: "minecraft:the_end", storage: root.appendingPathComponent("DIM1")),
        ]
        let custom = root.appendingPathComponent("dimensions").resolvingSymlinksInPath()
        if let enumerator = manager.enumerator(at: custom, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles) {
            for case let storage as URL in enumerator where Self.isDirectory(storage.appendingPathComponent("region")) {
                let parts = storage.resolvingSymlinksInPath().path.dropFirst(custom.path.count + 1).split(separator: "/")
                if parts.count >= 2 {
                    let folder = root.appendingPathComponent("dimensions/" + parts.joined(separator: "/"))
                    values.append(WorldDimension(id: String(parts[0]) + ":" + parts.dropFirst().joined(separator: "/"), storage: folder))
                }
                enumerator.skipDescendants()
            }
        }
        return values.filter { Self.isDirectory($0.storage.appendingPathComponent("region")) }
    }

    package static func resolvingLevelFile(_ input: URL) -> URL {
        guard input.lastPathComponent == "level.dat", !isDirectory(input) else { return input }
        return input.deletingLastPathComponent()
    }

    static func hasLevelFile(_ directory: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent("level.dat").path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    package static func isDirectory(_ file: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: file.path, isDirectory: &directory) && directory.boolValue
    }
}
