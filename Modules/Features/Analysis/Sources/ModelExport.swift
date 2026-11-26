import Assets
import CryptoKit
import FileIO
import Foundation
import Meshing
import Voxel
import WorldModel
import simd

package enum ModelFormat: String, CaseIterable, Sendable {
    case usdz, obj, glb, stl, vox

    package var loss: String? {
        switch self {
        case .obj: "OBJ viewers choose alpha cutoff, sidedness, filtering and layer order; these may differ from Structura"
        case .stl: "STL keeps the shape only, without colors or textures"
        case .vox: "VOX keeps colored cubes; block shapes, textures and creatures are left out"
        default: nil
        }
    }

    package func loss(for mesh: SurfaceMesh) -> String? {
        if self == .usdz, mesh.faces.contains(where: { SceneExport.usdaColor($0) == nil }) {
            return "USDZ omits corner shading; choose GLB to preserve it"
        }
        return loss
    }
}

package struct ModelExportResult: Sendable {
    package let files: [URL]
    package let simplified: [String]
    package let loss: String?

    package var warnings: [String] {
        (simplified.isEmpty ? [] : ["Simplified block models: " + simplified.prefix(12).joined(separator: ", ")]) + (loss.map { [$0] } ?? [])
    }
    package init(files: [URL], simplified: [String], loss: String?) {
        self.files = files
        self.simplified = simplified
        self.loss = loss
    }
}

package enum ModelExport {
    private static let ownerFile = ".structura-owner"

    package struct Companions {
        package let materials: URL
        package let textures: URL
        let owner: Data

        package init(_ model: URL) {
            let name = model.lastPathComponent
            let encoded = name.utf8.map { byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || [45, 46].contains(byte)
                    ? String(UnicodeScalar(byte)) : String(format: "_%02X", byte)
            }.joined()
            let base = encoded.utf8.count <= 200 ? encoded : "_long-" + SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
            materials = model.deletingLastPathComponent().appendingPathComponent(base + ".mtl")
            textures = model.deletingLastPathComponent().appendingPathComponent(base + "-textures")
            owner = Data(("# Structura OBJ owner " + Data(name.utf8).base64EncodedString() + "\n").utf8)
        }
    }

    package static func write(_ value: BlockClipboard, materials: MaterialLibrary, to file: URL, strict: Bool, replacing: Bool) throws -> ModelExportResult {
        try value.validate()
        guard let format = ModelFormat(rawValue: file.pathExtension.lowercased()) else {
            throw WorldError.invalid("Choose a " + ModelFormat.allCases.map { "." + $0.rawValue }.joined(separator: ", ") + " file")
        }
        let manager = FileManager.default
        let parent = file.deletingLastPathComponent()
        let companions = format == .obj ? Companions(file) : nil
        let targets = (companions.map { [$0.textures, $0.materials] } ?? []) + [file]
        let modelExists = try fileType(file) != nil
        let replacesModel = replacing && modelExists
        var replacements: Set<URL> = replacesModel ? [file] : []
        let allowsCompanionReplacement: Bool
        if let companions, replacing {
            allowsCompanionReplacement = modelExists ? try hasOwner(file, owner: companions.owner) : true
            if allowsCompanionReplacement {
                for target in [companions.textures, companions.materials] where try fileType(target) != nil { replacements.insert(target) }
            }
        } else {
            allowsCompanionReplacement = false
        }
        if !replacing, let existing = targets.first(where: { manager.fileExists(atPath: $0.path) }) {
            throw WorldError.invalid("\(existing.lastPathComponent) already exists; choose a new destination")
        }
        if let companions { try checkCompanions(companions, model: file, replacing: allowsCompanionReplacement) }
        let staging = parent.appendingPathComponent(".structura-export-" + UUID().uuidString)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(file.lastPathComponent)
        let hasBlocks = value.indices.contains { $0 != BlockClipboard.omitted && !value.palette[Int($0)].isAir }
        guard hasBlocks || format != .vox && value.entities?.isEmpty == false else {
            throw WorldError.invalid(format == .vox ? "The selection has no blocks to export" : "The selection has no blocks or creatures to export")
        }
        var simplified: [String] = []
        var loss = format.loss
        func surface() throws -> SurfaceMesh {
            let mesh = ExportImages.prepared(try SurfaceMesh.build(value, materials: materials))
            guard !mesh.faces.isEmpty else { throw WorldError.invalid("The selection has no visible blocks to export") }
            guard !strict || mesh.limitations.isEmpty else {
                throw WorldError.invalid("Some models are approximate: \(mesh.limitations.prefix(12).joined(separator: ", ")). Allow loss to export them")
            }
            loss = format.loss(for: mesh)
            if strict, format == .usdz, let loss { throw WorldError.invalid(loss + ". Allow loss to export it") }
            simplified = mesh.limitations
            return mesh
        }
        switch format {
        case .vox:
            guard !strict else { throw WorldError.invalid("VOX keeps only colored cubes; allow loss to export it") }
            try DurableFile.write(VOXExport.encode(value, materials: materials), to: staged)
        case .stl:
            try writeSTL(surface(), to: staged)
        case .usdz, .glb, .obj:
            let mesh = try surface()
            let textures = try ExportImages.textures(materials, used: Set(mesh.faces.map(\.texture)), pixelScale: format == .usdz ? 16 : 1)
            guard mesh.faces.allSatisfy({ textures[$0.texture] != nil }) else { throw WorldError.invalid("Export texture is unavailable") }
            if format == .usdz {
                try writeUSDZ(mesh, textures: textures, work: staging, to: staged)
            } else if format == .glb {
                try SceneExport.glb(mesh, textures: textures, to: staged)
            } else if let companions {
                let opacity = try ExportImages.textures(materials, used: Set(mesh.faces.map(\.texture)), opacity: true)
                try writeOBJ(mesh, textures: textures, opacity: opacity, to: staged, companions: companions, staging: staging)
            }
        }
        if let companions { try checkCompanions(companions, model: file, replacing: allowsCompanionReplacement) }
        try ExportPublication.install(targets, from: staging, replacing: replacements)
        return ModelExportResult(files: targets, simplified: simplified, loss: loss)
    }

    package static func textureName(_ id: Int) -> String { id == -1 ? "objects.png" : "texture-\(id).png" }
    package static func opacityName(_ id: Int) -> String { id == -1 ? "objects-opacity.png" : "texture-\(id)-opacity.png" }

    private static func fileType(_ file: URL) throws -> FileAttributeType? {
        do { return try FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile
        { return nil }
    }

    private static func hasOwner(_ file: URL, owner: Data) throws -> Bool {
        guard try fileType(file) == .typeRegular else { return false }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try handle.read(upToCount: owner.count) == owner
    }

    private static func checkCompanions(_ companions: Companions, model: URL, replacing: Bool) throws {
        let modelMatches: Bool
        if try fileType(model) == nil { modelMatches = true } else { modelMatches = try hasOwner(model, owner: companions.owner) }
        for file in [companions.materials, companions.textures] where try fileType(file) != nil {
            guard replacing, modelMatches else {
                throw WorldError.invalid("\(file.lastPathComponent) belongs to another export; choose a new destination")
            }
            if file == companions.materials {
                guard try hasOwner(file, owner: companions.owner) else {
                    throw WorldError.invalid("\(file.lastPathComponent) is not owned by this model; choose a new destination")
                }
            } else {
                try checkTextureFolder(file, owner: companions.owner)
            }
        }
    }

    private static func checkTextureFolder(_ folder: URL, owner: Data) throws {
        let manager = FileManager.default
        let conflict = WorldError.invalid("\(folder.lastPathComponent) holds other files or links; choose another name")
        let attributes: [FileAttributeKey: Any]
        do { attributes = try manager.attributesOfItem(atPath: folder.path) } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw conflict }
        let marker = folder.appendingPathComponent(ownerFile)
        guard try hasOwner(marker, owner: owner), try BoundedFile.read(marker, limit: owner.count, reason: conflict.localizedDescription) == owner else {
            throw conflict
        }
        for file in try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let type = try manager.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType
            guard type == .typeRegular, file.lastPathComponent == ownerFile || isTextureFile(file.lastPathComponent) else { throw conflict }
        }
    }

    private static func isTextureFile(_ name: String) -> Bool {
        if name == ".DS_Store" || name == textureName(-1) || name == opacityName(-1) { return true }
        guard name.hasPrefix("texture-"), name.hasSuffix(".png") else { return false }
        let stem = name.dropFirst("texture-".count).dropLast(".png".count)
        let digits = stem.hasSuffix("-opacity") ? stem.dropLast("-opacity".count) : stem
        guard let index = Int(digits), index >= 0 || index < -1 else { return false }
        return name == textureName(index) || name == opacityName(index)
    }

    private static func writeUSDZ(_ mesh: SurfaceMesh, textures: [Int: Data], work: URL, to file: URL) throws {
        let text = work.appendingPathComponent("model.usda")
        let binary = work.appendingPathComponent("model.usdc")
        try SceneExport.usda(mesh, to: text)
        let root = try USDConversion.binary(text, to: binary) ? binary : text
        let bytes = try BoundedFile.read(root, limit: USDZArchive.limit, reason: ExportTooLarge(format: "USDZ", limit: USDZArchive.limit).localizedDescription)
        try USDZArchive.write(
            [(root.lastPathComponent, bytes)] + textures.keys.sorted().map { (textureName($0), textures[$0]!) }, to: file)
    }

    private static func writeOBJ(_ mesh: SurfaceMesh, textures: [Int: Data], opacity: [Int: Data], to file: URL, companions: Companions, staging: URL) throws {
        let folder = companions.textures.lastPathComponent
        try DurableFile.write(companions.owner, to: staging.appendingPathComponent(folder).appendingPathComponent(ownerFile))
        for (id, data) in textures { try DurableFile.write(data, to: staging.appendingPathComponent(folder).appendingPathComponent(textureName(id))) }
        for (id, data) in opacity { try DurableFile.write(data, to: staging.appendingPathComponent(folder).appendingPathComponent(opacityName(id))) }
        let obj = try ExportFile(file)
        var mtl = String(decoding: companions.owner, as: UTF8.self)
        var names: [String: String] = [:]
        try obj.write(String(decoding: companions.owner, as: UTF8.self) + "mtllib \(companions.materials.lastPathComponent)\no Structura\n")
        for (index, face) in mesh.faces.enumerated() {
            let key = "\(face.texture):\(face.color):\(face.material.emissive):\(face.material.shaded)"
            let name: String
            if let existing = names[key] {
                name = existing
            } else {
                name = "m\(names.count)"
                names[key] = name
                let texture = folder + "/" + textureName(face.texture)
                mtl +=
                    "newmtl \(name)\nKd \(face.color.x) \(face.color.y) \(face.color.z)\nd \(face.color.w)\nmap_Kd \(texture)\nmap_d \(folder)/\(opacityName(face.texture))\n"
                if face.material.emissive || !face.material.shaded { mtl += "illum 0\nKe \(face.color.x) \(face.color.y) \(face.color.z)\nmap_Ke \(texture)\n" }
                mtl += "\n"
            }
            var lines = "usemtl \(name)\n"
            for p in face.points { lines += "v \(p.x) \(p.y) \(p.z)\n" }
            for uv in face.uv { lines += "vt \(uv.x) \(1-uv.y)\n" }
            lines += "f " + (1...4).map { "\(index*4+$0)/\(index*4+$0)" }.joined(separator: " ") + "\n"
            try obj.write(lines)
        }
        try obj.close()
        try DurableFile.write(Data(mtl.utf8), to: staging.appendingPathComponent(companions.materials.lastPathComponent))
    }

    private static func writeSTL(_ mesh: SurfaceMesh, to file: URL) throws {
        let stl = try ExportFile(file)
        var header = Data(repeating: 0, count: 80)
        header.appendLittleEndian(UInt32(mesh.faces.count * 2))
        try stl.write(header)
        var chunk = Data()
        for face in mesh.faces {
            for triangle in [[0, 1, 2], [0, 2, 3]] {
                let a = face.points[triangle[0]]
                let b = face.points[triangle[1]]
                let c = face.points[triangle[2]]
                let cross = simd_cross(b - a, c - a)
                let normal = simd_length_squared(cross) > 0 ? simd_normalize(cross) : SIMD3<Float>.zero
                for p in [normal, a, b, c] { for axis in 0..<3 { chunk.appendLittleEndian(p[axis].bitPattern) } }
                chunk.append(contentsOf: [0, 0])
            }
            if chunk.count >= 1 << 20 {
                try stl.write(chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        try stl.write(chunk)
        try stl.close()
    }
}
