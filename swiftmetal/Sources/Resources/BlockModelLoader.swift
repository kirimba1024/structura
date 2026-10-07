import Foundation
import CryptoKit
import simd

struct ModelApplication: Decodable, Hashable {
    let model: String
    var x: Int = 0
    var y: Int = 0
    var uvlock = false
    var weight = 1
    private enum CodingKeys: String, CodingKey { case model,x,y,uvlock,weight }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decode(String.self,forKey: .model)
        x = try c.decodeIfPresent(Int.self,forKey: .x) ?? 0
        y = try c.decodeIfPresent(Int.self,forKey: .y) ?? 0
        uvlock = try c.decodeIfPresent(Bool.self,forKey: .uvlock) ?? false
        weight = try c.decodeIfPresent(Int.self,forKey: .weight) ?? 1
        guard [0,90,180,270].contains(x), [0,90,180,270].contains(y), (1...1024).contains(weight) else {
            throw WorldError.invalid("Invalid blockstate rotation or weight")
        }
    }
}

private struct ModelApplications: Decodable {
    let values: [ModelApplication]
    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let single = try? c.decode(ModelApplication.self) { values = [single] }
        else { values = try c.decode([ModelApplication].self) }
        guard !values.isEmpty, values.count <= 256 else { throw WorldError.invalid("Invalid blockstate alternatives") }
    }
}

private struct ModelState: Decodable {
    struct Part: Decodable { let when: ModelCondition?; let apply: ModelApplications }
    let variants: [String:ModelApplications]?
    let multipart: [Part]?
}

extension ModelCondition: Decodable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self = .all(try c.allKeys.sorted { $0.stringValue < $1.stringValue }.map { key in
            if key.stringValue == "OR" { return .any(try c.decode([ModelCondition].self,forKey: key)) }
            if key.stringValue == "AND" { return .all(try c.decode([ModelCondition].self,forKey: key)) }
            let value = try c.decode(String.self,forKey: key)
            return .property(key.stringValue,Set(value.split(separator: "|").map(String.init)))
        })
    }
}

struct ModelElement: Decodable {
    struct Rotation: Decodable { let origin: [Float]; let axis: String; let angle: Float; let rescale: Bool? }
    struct Face: Decodable { let uv: [Float]?; let texture: String; let cullface: String?; let rotation: Int?; let tintindex: Int? }
    let from: [Float]
    let to: [Float]
    let rotation: Rotation?
    let shade: Bool?
    let faces: [String:Face]
}

private struct ModelDefinition: Decodable {
    let parent: String?
    var textures: [String:String]?
    var elements: [ModelElement]?
}

final class BlockModelLoader {
    private let read: (String) throws -> Data?
    private let layers: [String:UInt16]
    private let opaque: Set<UInt16>
    private var definitions: [String:ModelDefinition] = [:]
    private var baked: [ModelApplication:BakedModel] = [:]
    private var quads: [ModelQuad] = []
    private var shapes: [ModelQuad:UInt32] = [:]
    private var fingerprint = SHA256()

    init(layers: [String:UInt16],opaque: Set<UInt16>,read: @escaping (String) throws -> Data?) {
        self.layers = layers; self.opaque = opaque; self.read = read
    }

    func load(states: [String],progress: @Sendable (LoadingStep) throws -> Void = { _ in }) throws -> BlockModels {
        var rules: [String:[ModelRule]] = [:], multipart = Set<String>()
        for (index,path) in states.sorted().enumerated() {
            try progress(LoadingStep(title: "Block models",completed: index,total: states.count))
            guard let raw = try data(path) else { continue }
            let state = try JSONDecoder().decode(ModelState.self,from: raw)
            let parts = path.split(separator: "/")
            guard parts.count == 4 else { throw WorldError.invalid("Invalid blockstate path: \(path)") }
            let name = String(parts[1])+":"+String(parts[3].dropLast(5))
            if let variants = state.variants {
                guard state.multipart == nil else { throw WorldError.invalid("Blockstate has both variants and multipart") }
                rules[name] = try variants.keys.sorted {
                    let a = $0.split(separator: ",").count, b = $1.split(separator: ",").count
                    return a == b ? $0 < $1 : a > b
                }.map { key in
                    let condition = try key.split(separator: ",").map { pair -> ModelCondition in
                        let parts = pair.split(separator: "=",maxSplits: 1)
                        guard parts.count == 2 else { throw WorldError.invalid("Invalid blockstate selector") }
                        return .property(String(parts[0]),Set(parts[1].split(separator: "|").map(String.init)))
                    }
                    return try ModelRule(condition: .all(condition),group: group(variants[key]!))
                }
            } else if let parts = state.multipart {
                multipart.insert(name)
                rules[name] = try parts.map { try ModelRule(condition: $0.when ?? .all([]),group: group($0.apply)) }
            } else { throw WorldError.invalid("Blockstate has no variants or multipart") }
        }
        try progress(LoadingStep(title: "Block models",completed: states.count,total: states.count))
        return BlockModels(rules: rules,multipart: multipart,quads: quads,fingerprint: Data(fingerprint.finalize()))
    }

    private func group(_ input: ModelApplications) throws -> ModelGroup {
        let choices = try input.values.map { try ModelChoice(model: model($0),weight: $0.weight) }
        return ModelGroup(choices: choices,totalWeight: choices.reduce(0) { $0+$1.weight })
    }

    private func data(_ path: String) throws -> Data? {
        guard let value = try read(path) else { return nil }
        guard value.count <= 2 << 20 else { throw WorldError.invalid("Block model resource exceeds limit") }
        fingerprint.update(data: Data((path+"\0").utf8)); fingerprint.update(data: value)
        return value
    }

    private func reference(_ name: String,category: String) throws -> String {
        let parts = name.split(separator: ":",maxSplits: 1)
        let namespace = parts.count == 2 ? String(parts[0]) : "minecraft"
        let value = String(parts.last ?? "")
        guard !value.contains(".."), !value.hasPrefix("/"), !value.isEmpty else { throw WorldError.invalid("Invalid model resource name") }
        return "assets/\(namespace)/\(category)/\(value).json"
    }

    private func definition(_ name: String,ancestors: Set<String> = []) throws -> ModelDefinition {
        let path = try reference(name,category: "models")
        if let ready = definitions[path] { return ready }
        guard ancestors.count < 32, !ancestors.contains(path) else { throw WorldError.invalid("Cyclic block model inheritance") }
        guard let raw = try data(path) else { throw WorldError.invalid("Missing block model: \(name)") }
        var value = try JSONDecoder().decode(ModelDefinition.self,from: raw)
        if let parent = value.parent, !parent.contains("builtin/") {
            let inherited = try definition(parent,ancestors: ancestors.union([path]))
            value.textures = (inherited.textures ?? [:]).merging(value.textures ?? [:]) { _,child in child }
            if value.elements == nil { value.elements = inherited.elements }
        }
        definitions[path] = value
        return value
    }

    private func texture(_ name: String,textures: [String:String]) throws -> UInt16 {
        var name = name, seen = Set<String>()
        while name.hasPrefix("#") {
            guard seen.insert(name).inserted, seen.count < 32 else { throw WorldError.invalid("Cyclic model texture reference") }
            guard let next = textures[String(name.dropFirst())] else { return 0 }
            name = next
        }
        let parts = name.split(separator: ":",maxSplits: 1)
        guard parts.count == 1 || parts[0] == "minecraft" else { return 0 }
        let path = String(parts.last ?? "")
        return layers[path.hasPrefix("block/") ? String(path.dropFirst(6)) : path] ?? 0
    }

    private func model(_ application: ModelApplication) throws -> BakedModel {
        var key = application; key.weight = 1
        if let result = baked[key] { return result }
        let source = try definition(application.model)
        var contained = true
        var faces: [ModelFace] = [], boundary = Array(repeating: FaceMask(),count: 6), occlusion = boundary
        var facePoints: [[SIMD3<Float>]] = [],opaqueFaces = Set<[SIMD3<Float>]>()
        for element in source.elements ?? [] {
            guard element.from.count == 3, element.to.count == 3,
                  (element.from+element.to).allSatisfy({ $0.isFinite && (-16...32).contains($0) }) else { throw WorldError.invalid("Invalid block model bounds") }
            let lo = SIMD3(element.from[0],element.from[1],element.from[2]), hi = SIMD3(element.to[0],element.to[1],element.to[2])
            for (face,name) in ModelGeometry.names.enumerated() {
                guard let input = element.faces[name] else { continue }
                var points = ModelGeometry.points(face,lo: lo,hi: hi)
                let cross = simd_cross(points[1]-points[0],points[2]-points[0])
                guard simd_length_squared(cross) > 0.0000001 else { continue }
                var normal = simd_normalize(cross)
                if let r = element.rotation {
                    guard r.origin.count == 3, r.origin.allSatisfy(\.isFinite), let axis = ["x","y","z"].firstIndex(of: r.axis),
                          [-45.0,-22.5,0,22.5,45].contains(r.angle) else { throw WorldError.invalid("Invalid model element rotation") }
                    let origin = SIMD3(r.origin[0],r.origin[1],r.origin[2])
                    var scale = SIMD3<Float>(repeating: r.rescale == true ? 1/cos(r.angle * .pi/180) : 1); scale[axis] = 1
                    points = points.map { ModelGeometry.rotate(($0-origin)*scale,axis: axis,degrees: r.angle)+origin }
                    normal = ModelGeometry.rotate(normal,axis: axis,degrees: r.angle)
                }
                let x = application.x, y = application.y
                points = points.map { (ModelGeometry.turn($0-SIMD3(repeating: 8),x: x,y: y)+SIMD3(repeating: 8))/16 }
                contained = contained && points.allSatisfy { $0.min() >= -0.0001 && $0.max() <= 1.0001 }
                normal = ModelGeometry.turn(normal,x: x,y: y)
                let direction = ModelGeometry.direction(normal)
                let shade: Float = element.shade == false ? 1 : normal.x*normal.x*0.75+normal.z*normal.z*0.86+normal.y*normal.y*(normal.y >= 0 ? 1 : 0.55)
                let uv = input.uv ?? ModelGeometry.defaultUV(face,lo: lo,hi: hi)
                guard uv.count == 4, uv.allSatisfy({ $0.isFinite && (-64...64).contains($0) }),
                      [0,90,180,270].contains(input.rotation ?? 0) else { throw WorldError.invalid("Invalid model face UV") }
                let corners = [SIMD2(uv[0],uv[3]),SIMD2(uv[2],uv[3]),SIMD2(uv[2],uv[1]),SIMD2(uv[0],uv[1])].map { $0/16 }
                let turn = ((input.rotation ?? 0)/90+4-(application.uvlock ? ModelGeometry.uvLock(face,x: x,y: y) : 0))%4
                let canonical = ModelGeometry.points(direction,lo: .zero,hi: SIMD3(repeating: 1))
                let canonicalUV: [SIMD2<Float>] = [SIMD2(0,1),SIMD2(1,1),SIMD2(1,0),SIMD2(0,0)]
                let axisShade: Float = direction == 3 ? 1 : direction == 2 ? 0.55 : direction < 2 ? 0.75 : 0.86
                let cube = abs(shade-axisShade) < 0.0001 && (0..<4).allSatisfy {
                    simd_length_squared(points[$0]-canonical[$0]) < 0.000001 && corners[($0+turn)%4] == canonicalUV[$0]
                }
                let shape: UInt32
                if cube { shape = 0 }
                else {
                    let quad = ModelQuad(p0: SIMD4(points[0],shade),p1: SIMD4(points[1],shade),p2: SIMD4(points[2],shade),p3: SIMD4(points[3],shade),
                        uv0: corners[turn],uv1: corners[(turn+1)%4],uv2: corners[(turn+2)%4],uv3: corners[(turn+3)%4])
                    if let ready = shapes[quad] { shape = ready }
                    else {
                        guard quads.count < 1_000_000 else { throw WorldError.invalid("Block model geometry exceeds limit") }
                        shape = UInt32(quads.count)+2; shapes[quad] = shape; quads.append(quad)
                    }
                }
                let layer = try texture(input.texture,textures: source.textures ?? [:])
                let coverage = ModelGeometry.mask(points,face: direction,covering: true)
                let inside = ModelGeometry.mask(points,face: direction,covering: false)
                boundary[direction] = boundary[direction].union(inside)
                if opaque.contains(layer) { occlusion[direction] = occlusion[direction].union(inside) }
                let cull = input.cullface.flatMap { ModelGeometry.names.firstIndex(of: $0) }.map { ModelGeometry.direction(ModelGeometry.turn(ModelGeometry.normals[$0],x: x,y: y)) }
                let ambientCorners = points.map { point in UInt8(canonical.firstIndex { simd_length_squared($0-point) < 0.000001 } ?? 0) }
                faces.append(ModelFace(shape: shape,texture: layer,direction: direction,cull: cull == direction && !coverage.isEmpty ? cull : nil,
                                       coverage: coverage,tinted: (input.tintindex ?? -1) >= 0,
                                       doubleSided: !opaque.contains(layer) && (hi-lo).min() > 0.0001,
                                       ambientCorners: SIMD4(ambientCorners[0],ambientCorners[1],ambientCorners[2],ambientCorners[3])))
                facePoints.append(points)
                if opaque.contains(layer) { opaqueFaces.insert(points) }
            }
        }
        for index in faces.indices where !opaque.contains(faces[index].texture) && opaqueFaces.contains(facePoints[index]) {
            faces[index].overlay = true
            faces[index].doubleSided = false
        }
        let result = BakedModel(faces: faces,boundary: boundary,occlusion: occlusion,missing: faces.isEmpty || faces.contains { $0.texture == 0 },contained: contained)
        baked[key] = result
        return result
    }
}
