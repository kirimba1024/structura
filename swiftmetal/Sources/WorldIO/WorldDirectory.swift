import Foundation

struct WorldDimension: Identifiable, Sendable, Equatable {
    let id: String
    let storage: URL
    var name: String {
        switch id { case "minecraft:overworld": "Overworld"; case "minecraft:the_nether": "Nether"; case "minecraft:the_end": "The End"; default: id }
    }
}

struct WorldDirectory: Sendable {
    let root: URL
    let dimension: WorldDimension
    let relativePath: String

    init(_ input: URL) throws {
        let storage = input.standardizedFileURL
        var candidate = storage
        for _ in 0..<10 {
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("level.dat").path) {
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

    func dimensions() throws -> [WorldDimension] {
        let manager = FileManager.default
        var values = [WorldDimension(id: "minecraft:overworld",storage: root),WorldDimension(id: "minecraft:the_nether",storage: root.appendingPathComponent("DIM-1")),WorldDimension(id: "minecraft:the_end",storage: root.appendingPathComponent("DIM1"))]
        let custom = root.appendingPathComponent("dimensions")
        if let enumerator = manager.enumerator(at: custom,includingPropertiesForKeys: [.isDirectoryKey],options: .skipsHiddenFiles) {
            for case let file as URL in enumerator where file.lastPathComponent == "region" {
                let storage = file.deletingLastPathComponent(),parts = storage.path.dropFirst(custom.path.count+1).split(separator: "/")
                if parts.count >= 2 { values.append(WorldDimension(id: String(parts[0])+":"+parts.dropFirst().joined(separator: "/"),storage: storage)) }
                enumerator.skipDescendants()
            }
        }
        return values.filter { manager.fileExists(atPath: $0.storage.appendingPathComponent("region").path) }.sorted { $0.name < $1.name }
    }
}
