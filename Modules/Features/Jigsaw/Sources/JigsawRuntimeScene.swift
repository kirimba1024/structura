import FileIO
import Formats
import Foundation
import JigsawCore
import Voxel
import WorldFiles
import WorldModel

package enum JigsawRuntimeScene {
    static func retainRun(_ directory: URL) throws -> URL? {
        let root = directory.deletingLastPathComponent()
        for name in ["process.json", "result.json"] {
            if let bytes = try? BoundedFile.read(directory.appendingPathComponent(name), limit: 256 << 10, reason: "Preview report exceeds 256 KiB") {
                try DurableFile.write(bytes, to: root.appendingPathComponent("latest-" + name))
            }
        }
        guard let handle = try? FileHandle(forReadingFrom: directory.appendingPathComponent("server.log")) else { return nil }
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size > 256 << 10 ? size - (256 << 10) : 0)
        let log = root.appendingPathComponent("latest.log")
        try DurableFile.write(try handle.read(upToCount: 256 << 10) ?? Data(), to: log)
        return log
    }

    package static func layout(starts: [NBT], project: JigsawProject, point: BlockPosition, seed: Int64) throws -> JigsawAssembly {
        func position(_ node: NBT) -> BlockPosition? {
            if let x = node["PosX"]?.integer, let y = node["PosY"]?.integer, let z = node["PosZ"]?.integer { return BlockPosition(x: x, y: y, z: z) }
            let values: [Int]
            if case .ints(let raw)? = node["pos"] { values = raw.map(Int.init) } else { values = node["pos"]?.items.compactMap(\.integer) ?? [] }
            return values.count == 3 ? BlockPosition(x: values[0], y: values[1], z: values[2]) : nil
        }
        let candidates = starts.filter { !($0["Children"]?.items ?? []).isEmpty }
        guard
            let start = candidates.min(by: { a, b in
                func distance(_ start: NBT) -> Double {
                    let p = start["Children"]?.items.compactMap(position).first ?? point
                    let dx = Double(p.x - point.x)
                    let dz = Double(p.z - point.z)
                    return dx * dx + dz * dz
                }
                return distance(a) < distance(b)
            })
        else { throw WorldError.invalid("Minecraft saved no assembly pieces") }
        let children = start["Children"]?.items ?? []
        guard children.count <= 1024 else { throw WorldError.invalid("The generated assembly exceeds 1024 pieces") }
        let rotations = ["NONE": 0, "CLOCKWISE_90": 1, "CLOCKWISE_180": 2, "COUNTERCLOCKWISE_90": 3]
        var instances: [JigsawAssembly.Instance] = []
        for (index, node) in children.enumerated() {
            guard let part = node["pool_element"]?["location"]?.text,
                project.parts.contains(where: { $0.id == part }), let p = position(node),
                let rotation = node["rotation"]?.text, let turns = rotations[rotation]
            else {
                throw WorldError.invalid("Minecraft saved a piece without a supported source template, position or rotation")
            }
            instances.append(.init(id: "piece-\(index)", part: part, position: p, turns: turns))
        }
        var assembly = JigsawAssembly(
            instances: instances, sourceFingerprints: Dictionary(uniqueKeysWithValues: project.parts.map { ($0.id, $0.fingerprint) }),
            seed: seed, runtime: "Minecraft " + JigsawProfile.minecraft)
        assembly.sourceDimensions = Dictionary(uniqueKeysWithValues: project.parts.map { ($0.id, $0.dimensions) })
        try assembly.verified(in: project)
        assembly.connections = matchingJoints(assembly, project: project)
        return assembly
    }

    private static func matchingJoints(_ assembly: JigsawAssembly, project: JigsawProject) -> [JigsawAssembly.Connection] {
        struct Port {
            let instance: String
            let connector: JigsawConnector
            let world: BlockPosition
            let front: BlockPosition
            let top: BlockPosition
            var key: String { instance + ":" + connector.id }
        }
        var ports: [BlockPosition: [Port]] = [:]
        for instance in assembly.instances {
            for connector in project.parts.first(where: { $0.id == instance.part })?.connectors ?? [] {
                func rotated(_ value: SIMD3<Double>) -> BlockPosition {
                    instance.vector(BlockPosition(x: Int(value.x), y: Int(value.y), z: Int(value.z)))
                }
                let port = Port(
                    instance: instance.id, connector: connector, world: instance.world(connector.point), front: rotated(connector.front),
                    top: rotated(connector.top))
                ports[port.world, default: []].append(port)
            }
        }
        var result: [JigsawAssembly.Connection] = []
        var known = Set<String>()
        for port in ports.values.flatMap({ $0 }).sorted(by: { $0.key < $1.key }) where port.connector.pool != "minecraft:empty" {
            let candidates = (ports[port.world + port.front] ?? []).filter {
                $0.instance != port.instance && $0.front == .zero - port.front && port.connector.target == $0.connector.name
                    && (port.connector.joint == "rollable" || port.top == $0.top)
            }
            guard candidates.count == 1, let next = candidates.first else { continue }
            let id = [port.key, next.key].sorted().joined(separator: "|")
            if known.insert(id).inserted {
                result.append(.init(id: id, from: port.instance, fromPoint: port.connector.point, to: next.instance, toPoint: next.connector.point))
            }
        }
        return result
    }

    package static func capture(_ result: JigsawRuntimeResult, project: JigsawProject, check: @Sendable () throws -> Void = {}) throws -> JigsawAssembly {
        var reader = NBTReader(
            try BoundedFile.read(result.directory.appendingPathComponent("structure-starts.nbt"), limit: 8 << 20, reason: "Assembly metadata exceeds 8 MiB"))
        let root = try reader.read()
        var assembly = try layout(starts: root["starts"]?.items ?? [], project: project, point: result.point, seed: result.seed)
        let bounds = try assembly.bounds(in: project)
        let world = AnvilReader(world: result.world)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in bounds.columns {
            try check()
            guard var column = try world.read(address) else { throw WorldError.invalid("A generated assembly chunk is missing") }
            guard column.quarantined?.isEmpty != false else { throw WorldError.invalid("A generated chunk contains unreadable data") }
            if let source = try world.source(address, folder: "entities") {
                column.entities = try AnvilReader.entities(source, address: address)
            }
            columns[address] = column
        }
        let blocks = try ClipboardCapture.read(bounds, columns: columns, check: check)
        let data = try StructureFormat.encodedRoot(StructureFormat.root(blocks, spongeVersion: nil), extension: "nbt")
        guard data.count <= 8 << 20 else { throw WorldError.invalid("The generated preview exceeds 8 MiB of compressed geometry") }
        assembly.rendered = .init(
            template: data, instances: assembly.instances, sourceDimensions: assembly.sourceDimensions ?? [:], sourceFingerprints: assembly.sourceFingerprints)
        return assembly
    }
}
