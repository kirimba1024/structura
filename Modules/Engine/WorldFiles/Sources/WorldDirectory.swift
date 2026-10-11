import Voxel
import Meshing
import WorldModel
import Foundation

package struct WorldDimension: Identifiable, Sendable, Equatable {
    package let id: String
    package let storage: URL
    package var name: String {
        switch id { case "minecraft:overworld": "Overworld"; case "minecraft:the_nether": "Nether"; case "minecraft:the_end": "The End"; default: id }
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

    package var usesDimensionFolders: Bool {
        ["overworld","the_nether","the_end"].contains { Self.isDirectory(root.appendingPathComponent("dimensions/minecraft/"+$0)) }
    }

    package init(_ input: URL) throws {
        var storage = input.standardizedFileURL
        var candidate = storage
        for _ in 0..<10 {
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("level.dat").path) {
                if storage == candidate {
                    let modern = candidate.appendingPathComponent("dimensions/minecraft/overworld")
                    if Self.isDirectory(modern) {
                        guard !Self.isDirectory(candidate.appendingPathComponent("region")) else {
                            throw WorldError.invalid("Both world layouts contain the Overworld; opening is ambiguous")
                        }
                        storage = modern
                    }
                }
                let relative = storage.path == candidate.path ? "" : String(storage.path.dropFirst(candidate.path.count+1))
                let id: String
                switch relative {
                case "": id = "minecraft:overworld"
                case "DIM-1": id = "minecraft:the_nether"
                case "DIM1": id = "minecraft:the_end"
                default:
                    let parts = relative.split(separator: "/")
                    guard parts.count >= 3,parts[0] == "dimensions" else { throw WorldError.invalid("Choose a world or a dimension folder") }
                    id = String(parts[1])+":"+parts.dropFirst(2).joined(separator: "/")
                }
                root = candidate; relativePath = relative; dimension = WorldDimension(id: id,storage: storage); return
            }
            let parent = candidate.deletingLastPathComponent()
            if parent == candidate { break }; candidate = parent
        }
        throw WorldError.invalid("The world has no level.dat")
    }

    package func dimensions() throws -> [WorldDimension] {
        let manager = FileManager.default
        var values = [WorldDimension(id: "minecraft:overworld",storage: root),WorldDimension(id: "minecraft:the_nether",storage: root.appendingPathComponent("DIM-1")),WorldDimension(id: "minecraft:the_end",storage: root.appendingPathComponent("DIM1"))]
        let custom = root.appendingPathComponent("dimensions").resolvingSymlinksInPath()
        if let enumerator = manager.enumerator(at: custom,includingPropertiesForKeys: [.isDirectoryKey],options: .skipsHiddenFiles) {
            for case let storage as URL in enumerator where Self.isDirectory(storage.appendingPathComponent("region")) {
                let parts = storage.resolvingSymlinksInPath().path.dropFirst(custom.path.count+1).split(separator: "/")
                if parts.count >= 2 {
                    let folder = root.appendingPathComponent("dimensions/"+parts.joined(separator: "/"))
                    values.append(WorldDimension(id: String(parts[0])+":"+parts.dropFirst().joined(separator: "/"),storage: folder))
                }
                enumerator.skipDescendants()
            }
        }
        values = values.filter { Self.isDirectory($0.storage.appendingPathComponent("region")) }
        var identities = Set<String>()
        for value in values {
            guard identities.insert(value.id).inserted else {
                throw WorldError.invalid("Both world layouts contain \(value.name); opening is ambiguous")
            }
        }
        return values.sorted { $0.name < $1.name }
    }

    private static func isDirectory(_ file: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: file.path,isDirectory: &directory) && directory.boolValue
    }
}
