import Concurrency
import CryptoKit
import Foundation
import Minecraft
import RenderStyle
import WorldModel
import simd

private struct ModelApplications: Decodable {
    let values: [ModelApplication]
    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let single = try? c.decode(ModelApplication.self) { values = [single] } else { values = try c.decode([ModelApplication].self) }
        guard !values.isEmpty, values.count <= 256 else { throw WorldError.invalid("Invalid blockstate alternatives") }
    }
}

private struct ModelState: Decodable {
    struct Part: Decodable {
        let when: ModelCondition?
        let apply: ModelApplications
    }
    let variants: [String: ModelApplications]?
    let multipart: [Part]?
}

extension ModelCondition: Decodable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
    package init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self = .all(
            try c.allKeys.sorted { $0.stringValue < $1.stringValue }.map { key in
                if key.stringValue == "OR" { return .any(try c.decode([ModelCondition].self, forKey: key)) }
                if key.stringValue == "AND" { return .all(try c.decode([ModelCondition].self, forKey: key)) }
                let value = try c.decode(String.self, forKey: key)
                return .property(key.stringValue, Set(value.split(separator: "|").map(String.init)))
            })
    }
}

package final class BlockModelLoader {
    private let read: (String) throws -> Data?
    private let layers: [String: UInt16]
    private let opaque: Set<UInt16>
    private let translucent: Set<UInt16>
    private var definitions: [String: ModelDefinition] = [:]
    private var baked: [ModelApplication: BakedModel] = [:]
    private var quads: [ModelQuad] = []
    private var shapes: [ModelQuad: UInt32] = [:]
    private var fingerprint = SHA256()

    package init(layers: [String: UInt16], opaque: Set<UInt16>, translucent: Set<UInt16> = [], read: @escaping (String) throws -> Data?) {
        self.layers = layers
        self.opaque = opaque
        self.translucent = translucent
        self.read = read
    }

    package func load(states: [String], progress: @Sendable (LoadingStep) throws -> Void = { _ in }) throws -> BlockModels {
        var rules: [String: [ModelRule]] = [:]
        var multipart = Set<String>()
        for (index, path) in states.sorted().enumerated() {
            try progress(LoadingStep(title: "Block models", completed: index, total: states.count))
            guard let raw = try data(path) else { continue }
            let state = try JSONDecoder().decode(ModelState.self, from: raw)
            guard let identifier = BlockResource.identifier(path, category: "blockstates", suffix: ".json") else {
                throw WorldError.invalid("Invalid blockstate path: \(path)")
            }
            let name = identifier.identifier
            if let variants = state.variants {
                guard state.multipart == nil else { throw WorldError.invalid("Blockstate has both variants and multipart") }
                rules[name] = try variants.keys.sorted().map { key in
                    let condition = try key.split(separator: ",").map { pair -> ModelCondition in
                        let parts = pair.split(separator: "=", maxSplits: 1)
                        guard parts.count == 2 else { throw WorldError.invalid("Invalid blockstate selector") }
                        return .property(String(parts[0]), Set(parts[1].split(separator: "|").map(String.init)))
                    }
                    return try ModelRule(condition: .all(condition), group: group(variants[key]!))
                }
            } else if let parts = state.multipart {
                multipart.insert(name)
                rules[name] = try parts.map { try ModelRule(condition: $0.when ?? .all([]), group: group($0.apply)) }
            } else {
                throw WorldError.invalid("Blockstate has no variants or multipart")
            }
        }
        for name in ["minecraft:end_portal", "minecraft:end_gateway"] {
            guard let texture = layers[PortalResources.textureName(for: name)], let entries = rules[name],
                entries.allSatisfy({ $0.group.choices.allSatisfy { $0.model.faces.isEmpty } }),
                let portal = PortalBlockModels.make(name: name, texture: texture, offset: quads.count)
            else { continue }
            quads += portal.quads
            rules[name] = [ModelRule(condition: .all([]), group: ModelGroup(choices: [ModelChoice(model: portal.model, weight: 1)], totalWeight: 1))]
            multipart.remove(name)
        }
        try progress(LoadingStep(title: "Block models", completed: states.count, total: states.count))
        return BlockModels(rules: rules, multipart: multipart, quads: quads, fingerprint: Data(fingerprint.finalize()))
    }

    private func group(_ input: ModelApplications) throws -> ModelGroup {
        let choices = try input.values.map { try ModelChoice(model: model($0), weight: $0.weight) }
        return ModelGroup(choices: choices, totalWeight: choices.reduce(0) { $0 + $1.weight })
    }

    private func data(_ path: String) throws -> Data? {
        guard let value = try read(path) else { return nil }
        guard value.count <= 2 << 20 else { throw WorldError.invalid("Block model resource exceeds limit") }
        fingerprint.update(data: Data((path + "\0").utf8))
        fingerprint.update(data: value)
        return value
    }

    private func reference(_ name: String, category: String) throws -> String {
        let parts = name.split(separator: ":", maxSplits: 1)
        let namespace = parts.count == 2 ? String(parts[0]) : "minecraft"
        let value = String(parts.last ?? "")
        guard !value.contains(".."), !value.hasPrefix("/"), !value.isEmpty else { throw WorldError.invalid("Invalid model resource name") }
        return "assets/\(namespace)/\(category)/\(value).json"
    }

    private func definition(_ name: String, ancestors: Set<String> = []) throws -> ModelDefinition {
        let path = try reference(name, category: "models")
        if let ready = definitions[path] { return ready }
        guard ancestors.count < 32, !ancestors.contains(path) else { throw WorldError.invalid("Cyclic block model inheritance") }
        guard let raw = try data(path) else { throw WorldError.invalid("Missing block model: \(name)") }
        var value = try JSONDecoder().decode(ModelDefinition.self, from: raw)
        if let parent = value.parent, !parent.contains("builtin/") {
            let inherited = try definition(parent, ancestors: ancestors.union([path]))
            value.textures = (inherited.textures ?? [:]).merging(value.textures ?? [:]) { _, child in child }
            if value.elements == nil { value.elements = inherited.elements }
            if value.ambientOcclusion == nil { value.ambientOcclusion = inherited.ambientOcclusion }
        }
        definitions[path] = value
        return value
    }

    private func texture(_ name: String, textures: [String: ModelTexture]) throws -> (layer: UInt16, translucent: Bool, forced: Bool) {
        var name = name
        var seen = Set<String>()
        var forced = false
        while name.hasPrefix("#") || textures[name] != nil {
            let key = name.hasPrefix("#") ? String(name.dropFirst()) : name
            guard seen.insert(key).inserted, seen.count < 32 else { throw WorldError.invalid("Cyclic model texture reference") }
            guard let next = textures[key] else { return (0, false, false) }
            name = next.sprite
            forced = forced || next.forceTranslucent
        }
        let identifier = ResourceIdentifier(name)
        let path = identifier.path.hasPrefix("block/") ? String(identifier.path.dropFirst(6)) : identifier.path
        let layer = layers[BlockResource.layerKey(ResourceIdentifier(identifier.namespace + ":" + path))] ?? 0
        return (layer, forced || translucent.contains(layer), forced)
    }

    private func model(_ application: ModelApplication) throws -> BakedModel {
        var key = application
        key.weight = 1
        if let result = baked[key] { return result }
        let source = try definition(application.model)
        var contained = true
        var faces: [ModelFace] = []
        var boundary = Array(repeating: FaceMask(), count: 6)
        var occlusion = boundary
        var facePoints: [[SIMD3<Float>]] = []
        var opaqueFaces = Set<[SIMD3<Float>]>()
        var approximateLighting = false
        for element in source.elements ?? [] {
            guard element.from.count == 3, element.to.count == 3,
                (element.from + element.to).allSatisfy({ $0.isFinite && (-16...32).contains($0) })
            else { throw WorldError.invalid("Invalid block model bounds") }
            let lo = SIMD3(element.from[0], element.from[1], element.from[2])
            let hi = SIMD3(element.to[0], element.to[1], element.to[2])
            for (face, name) in ModelGeometry.names.enumerated() {
                guard let input = element.faces[name] else { continue }
                var points = ModelGeometry.points(face, lo: lo, hi: hi)
                let cross = simd_cross(points[1] - points[0], points[2] - points[0])
                guard simd_length_squared(cross) > 0.0000001 else { continue }
                var normal = simd_normalize(cross)
                if let r = element.rotation {
                    points = points.map { r.rotate(($0 - r.origin) * r.scale) + r.origin }
                    normal = r.rotate(normal)
                }
                guard points.allSatisfy({ point in (0..<3).allSatisfy { point[$0].isFinite && abs(point[$0]) <= 65_536 } }) else {
                    throw WorldError.invalid("Transformed block model exceeds geometry limits")
                }
                let x = application.x
                let y = application.y
                let z = application.z
                points = points.map { (ModelGeometry.turn($0 - SIMD3(repeating: 8), x: x, y: y, z: z) + SIMD3(repeating: 8)) / 16 }
                contained = contained && points.allSatisfy { $0.min() >= -0.0001 && $0.max() <= 1.0001 }
                normal = ModelGeometry.turn(normal, x: x, y: y, z: z)
                let direction = ModelGeometry.direction(normal)
                let shade: Float
                if element.shade == false {
                    shade = 1
                } else if let override = element.shadeDirectionOverride {
                    guard let side = ModelGeometry.names.firstIndex(of: override) else { throw WorldError.invalid("Invalid shade direction override") }
                    shade = RenderFaceShade(UInt32(side))
                } else {
                    shade = RenderNormalShade(normal.x, normal.y, normal.z)
                }
                let uv = input.uv ?? ModelGeometry.defaultUV(face, lo: lo, hi: hi)
                guard uv.count == 4, uv.allSatisfy({ $0.isFinite && (-64...64).contains($0) }),
                    [0, 90, 180, 270].contains(input.rotation ?? 0)
                else { throw WorldError.invalid("Invalid model face UV") }
                let corners = [SIMD2(uv[0], uv[3]), SIMD2(uv[2], uv[3]), SIMD2(uv[2], uv[1]), SIMD2(uv[0], uv[1])].map { $0 / 16 }
                let turn = ((input.rotation ?? 0) / 90 + 4 - (application.uvlock ? ModelGeometry.uvLock(face, x: x, y: y, z: z) : 0)) % 4
                let canonical = ModelGeometry.points(direction, lo: .zero, hi: SIMD3(repeating: 1))
                let canonicalUV: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
                let axisShade = RenderFaceShade(UInt32(direction))
                let cube =
                    abs(shade - axisShade) < 0.0001
                    && (0..<4).allSatisfy {
                        simd_length_squared(points[$0] - canonical[$0]) < 0.000001 && corners[($0 + turn) % 4] == canonicalUV[$0]
                    }
                let shape: UInt32
                if cube {
                    shape = 0
                } else {
                    let quad = ModelQuad(
                        p0: SIMD4(points[0], shade), p1: SIMD4(points[1], shade), p2: SIMD4(points[2], shade), p3: SIMD4(points[3], shade),
                        uv0: corners[turn], uv1: corners[(turn + 1) % 4], uv2: corners[(turn + 2) % 4], uv3: corners[(turn + 3) % 4])
                    if let ready = shapes[quad] {
                        shape = ready
                    } else {
                        guard quads.count < 1_000_000 else { throw WorldError.invalid("Block model geometry exceeds limit") }
                        shape = UInt32(quads.count) + RenderModelShapeOffset
                        shapes[quad] = shape
                        quads.append(quad)
                    }
                }
                let resolved = try texture(input.texture, textures: source.textures ?? [:])
                let layer = resolved.layer
                let solid = opaque.contains(layer) && !resolved.translucent
                let coverage = ModelGeometry.mask(points, face: direction, covering: true)
                let inside = ModelGeometry.mask(points, face: direction, covering: false)
                boundary[direction] = boundary[direction].union(inside)
                if solid { occlusion[direction] = occlusion[direction].union(inside) }
                let cull = input.cullface.flatMap { ModelGeometry.names.firstIndex(of: $0) }.map {
                    ModelGeometry.direction(ModelGeometry.turn(ModelGeometry.normals[$0], x: x, y: y, z: z))
                }
                let exactCorners = points.map { point in canonical.firstIndex { simd_length_squared($0 - point) < 0.000001 } }
                let ambientCorners = exactCorners.map { UInt8($0 ?? 0) }
                var lightCoordinates: [SIMD2<Float>]?
                if exactCorners.contains(nil) {
                    let axis = direction / 2
                    if points.allSatisfy({ abs($0[axis] - points[0][axis]) < 0.0001 && $0.min() >= -0.0001 && $0.max() <= 1.0001 }) {
                        let u = canonical[1] - canonical[0]
                        let v = canonical[3] - canonical[0]
                        lightCoordinates = points.map { point in
                            SIMD2(simd_clamp(simd_dot(point - canonical[0], u), 0, 1), simd_clamp(simd_dot(point - canonical[0], v), 0, 1))
                        }
                    } else {
                        approximateLighting = true
                    }
                }
                faces.append(
                    ModelFace(
                        shape: shape, texture: layer, direction: direction, cull: cull == direction && !coverage.isEmpty ? cull : nil,
                        coverage: coverage, tinted: (input.tintindex ?? -1) >= 0,
                        doubleSided: !solid && (hi - lo).min() > 0.0001, translucent: resolved.translucent,
                        ambientCorners: SIMD4(ambientCorners[0], ambientCorners[1], ambientCorners[2], ambientCorners[3]), forceTranslucent: resolved.forced,
                        lightCoordinates: lightCoordinates))
                facePoints.append(points)
                if solid { opaqueFaces.insert(points) }
            }
        }
        for index in faces.indices where !opaque.contains(faces[index].texture) && opaqueFaces.contains(facePoints[index]) {
            faces[index].overlay = true
            faces[index].doubleSided = false
        }
        var nativeOcclusion: [FaceMask]?
        if faces.contains(where: \.forceTranslucent) {
            var masks = Array(repeating: FaceMask(), count: 6)
            for (face, points) in zip(faces, facePoints) where !face.forceTranslucent {
                masks[face.direction] = masks[face.direction].union(ModelGeometry.mask(points, face: face.direction, covering: false))
            }
            nativeOcclusion = masks
        }
        let result = BakedModel(
            faces: faces, boundary: boundary, occlusion: occlusion,
            missing: (faces.isEmpty && source.elements == nil) || faces.contains { $0.texture == 0 }, contained: contained, nativeOcclusion: nativeOcclusion,
            ambientOcclusion: source.ambientOcclusion ?? true, approximateLighting: approximateLighting)
        baked[key] = result
        return result
    }
}
