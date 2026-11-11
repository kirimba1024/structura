import CryptoKit
import FileIO
import Formats
import Foundation
import Voxel
import WorldModel

package struct LegacyDraftItem: Identifiable, Sendable {
    package let url: URL
    package let name: String
    package var id: String { url.path }
    package init(url: URL, name: String) {
        self.url = url
        self.name = name
    }
}

package enum LegacyDraftImport {
    package static func list() throws -> [LegacyDraftItem] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/structura-edit/drafts")
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
        var result: [LegacyDraftItem] = []
        for folder in folders.prefix(1000) {
            guard let current = try? json(folder.appendingPathComponent("current.json")), let generation = current["current"] as? String,
                generation.count == 32, generation.allSatisfy(\.isHexDigit)
            else { continue }
            let url = folder.appendingPathComponent(generation)
            guard let record = try? json(url.appendingPathComponent("record.json")) else { continue }
            let source = (record["source"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Untitled"
            result.append(LegacyDraftItem(url: url, name: source + " · " + String((record["updated"] as? String ?? generation).prefix(19))))
        }
        return result.sorted { $0.name > $1.name }
    }

    package static func recover(_ bundle: URL, to output: URL) throws {
        guard !FileManager.default.fileExists(atPath: output.path) else { throw WorldError.invalid("Choose a new recovery file") }
        if bundle.pathExtension == "sqlite" {
            try LegacyProjectImport.recover(bundle, to: output)
            return
        }
        let record = try json(bundle.appendingPathComponent("record.json"))
        if record["project_schema"] as? Int == 1 {
            let reference = try json(bundle.appendingPathComponent("project.json"))
            guard let revision = reference["revision"] as? Int, let project = reference["project_id"] as? String else {
                throw WorldError.invalid("Invalid project reference")
            }
            try LegacyProjectImport.recover(
                bundle.deletingLastPathComponent().appendingPathComponent("project.sqlite"), to: output, revision: revision, projectID: project)
            return
        }
        let patch = try json(bundle.appendingPathComponent("patch.json"))
        guard record["schema"] as? Int == 1, record["project_schema"] == nil, let files = record["files"] as? [String: String] else {
            throw WorldError.invalid("This importer supports legacy checkpoint bundles")
        }
        for (name, digest) in files {
            guard !name.contains("/"), name != ".", name != "..", let actual = try DurableFile.digest(bundle.appendingPathComponent(name)),
                actual.map({ String(format: "%02x", $0) }).joined() == digest
            else { throw WorldError.invalid("Legacy draft checksum mismatch") }
        }
        let bytes = try bounded(bundle.appendingPathComponent("base.nbt"))
        let root = try StructureFormat.decode(bytes, text: false)
        try StructureFormat.writeRoot(recovered(root, record: record, patch: patch), to: output, publication: .create)
    }

    package static func recovered(_ root: NBT, record: [String: Any], patch: [String: Any]) throws -> NBT {
        func isPlayer(_ entry: NBT) -> Bool { ["minecraft:player", "Player", "player"].contains(entry["nbt"]?["id"]?.text ?? "") }
        guard case .compound(var readable) = root else { throw WorldError.invalid("Invalid checkpoint root") }
        var players = root["entities"]?.items.filter(isPlayer) ?? []
        readable["entities"] = .list(type: 10, root["entities"]?.items.filter { !isPlayer($0) } ?? [])
        let value = try StructureFormat.read(.compound(readable), paletteIndex: record["palette"] as? Int ?? 0)
        var palette = value.palette
        var indices = value.indices
        var objects = Dictionary(uniqueKeysWithValues: value.objects.map { ($0.position, $0) })
        guard let cells = patch["cells"] as? [[Any]], cells.count <= 4_194_304 else { throw WorldError.invalid("Invalid legacy draft cells") }
        let bounds = value.selection(at: BlockPosition.zero)
        for item in cells {
            guard item.count == 2, let coordinates = item[0] as? [Int], coordinates.count == 3 else {
                throw WorldError.invalid("Invalid legacy draft position")
            }
            let p = BlockPosition(x: coordinates[0], y: coordinates[1], z: coordinates[2])
            guard bounds.contains(p) else { throw WorldError.invalid("A legacy edit lies outside its checkpoint; recover the full project") }
            let i = p.x + p.z * value.size.x + p.y * value.size.x * value.size.z
            if item[1] is NSNull {
                indices[i] = BlockClipboard.omitted
                objects[p] = nil
                continue
            }
            guard let cell = item[1] as? [String: Any], let identifier = cell["state"] as? String else { throw WorldError.invalid("Invalid legacy cell") }
            let state = try BlockState(identifier: identifier)
            if !palette.contains(state) { palette.append(state) }
            indices[i] = UInt32(palette.firstIndex(of: state)!)
            objects[p] = nil
            if cell["keep_nbt"] as? Bool == true {
                if let data = cell["data"] as? [String: Any], let text = data["nbt"] as? String {
                    objects[p] = BlockEntity(position: p, data: try SNBT.decode(text)).moved(to: p)
                } else if let source = cell["origin"] as? [Int], source.count == 3 {
                    let origin = BlockPosition(x: source[0], y: source[1], z: source[2])
                    objects[p] = value.objects.first { $0.position == origin }?.moved(to: p)
                }
            }
        }
        guard let entries = patch["entities"] as? [String: [String: Any]] else { throw WorldError.invalid("Invalid legacy entities") }
        let entities = try entries.keys.sorted().compactMap { key -> NBT? in
            guard let text = entries[key]?["record"] as? String else { throw WorldError.invalid("Invalid legacy entity record") }
            let root = try SNBT.decode(text)
            if isPlayer(root) {
                if !players.contains(root) { players.append(root) }
                return nil
            }
            guard case .compound(var fields)? = root["nbt"], let position = root["pos"] else { throw WorldError.invalid("Invalid legacy entity position") }
            fields["Pos"] = position
            return .compound(fields)
        }
        let recovered = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: palette, indices: indices,
            objects: objects.values.sorted { a, b in
                a.position.y != b.position.y
                    ? a.position.y < b.position.y : a.position.z != b.position.z ? a.position.z < b.position.z : a.position.x < b.position.x
            }, entities: entities)
        try recovered.validate()
        guard case .compound(var outputRoot) = try StructureFormat.root(recovered, spongeVersion: nil) else {
            throw WorldError.invalid("Invalid recovered structure")
        }
        if case .compound(let original) = root {
            let reserved: Set<String> = ["DataVersion", "size", "palette", "palettes", "blocks", "entities"]
            for (key, value) in original where !reserved.contains(key) { outputRoot[key] = value }
            let records = Dictionary(
                (root["blocks"]?.items ?? []).compactMap { block -> ([Int], NBT)? in
                    guard let point = block["pos"]?.items.compactMap(\.integer), point.count == 3 else { return nil }
                    return (point, block)
                }, uniquingKeysWith: { _, last in last })
            outputRoot["blocks"] = .list(
                type: 10,
                (outputRoot["blocks"]?.items ?? []).map { block in
                    let point = block["pos"]?.items.compactMap(\.integer) ?? []
                    guard case .compound(var fields)? = records[point], case .compound(let fresh) = block else { return block }
                    fields["nbt"] = nil
                    fields.merge(fresh) { _, new in new }
                    return .compound(fields)
                })
        }
        if !players.isEmpty { outputRoot["StructuraPreservedPlayers"] = .list(type: 10, players) }
        if let origin = record["origin"] as? [Int], origin.count == 3 {
            let checked = try LegacySection.translated(origin, by: [0, 0, 0])
            outputRoot["StructuraSourceOrigin"] = .ints(checked.map(Int32.init))
        }
        return .compound(outputRoot)
    }

    private static func bounded(_ file: URL) throws -> Data {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 128 << 20 else { throw WorldError.invalid("Legacy record exceeds 128 MiB") }
        return try Data(contentsOf: file)
    }
    private static func json(_ file: URL) throws -> [String: Any] {
        guard let fields = try JSONSerialization.jsonObject(with: bounded(file)) as? [String: Any] else { throw WorldError.invalid("Invalid legacy record") }
        return fields
    }
}
