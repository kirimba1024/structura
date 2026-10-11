import WorldModel
import Foundation
import simd

struct ModelQuad: Sendable, Hashable {
    let p0: SIMD4<Float>
    let p1: SIMD4<Float>
    let p2: SIMD4<Float>
    let p3: SIMD4<Float>
    let uv0: SIMD2<Float>
    let uv1: SIMD2<Float>
    let uv2: SIMD2<Float>
    let uv3: SIMD2<Float>
}

struct FaceMask: Sendable, Equatable {
    var bits = SIMD4<UInt64>.zero
    static let full = FaceMask(bits: SIMD4(repeating: .max))
    var isEmpty: Bool { bits == .zero }
    func contains(_ other: Self) -> Bool { bits & other.bits == other.bits }
    func union(_ other: Self) -> Self { Self(bits: bits | other.bits) }
    func intersection(_ other: Self) -> Self { Self(bits: bits & other.bits) }
}

struct ModelFace: Sendable {
    let shape: UInt32
    let texture: UInt16
    let direction: Int
    let cull: Int?
    let coverage: FaceMask
    let tinted: Bool
    var doubleSided = false
    var translucent = false
    var overlay = false
    var ambientCorners = SIMD4<UInt8>(0,1,2,3)
}

struct BakedModel: Sendable {
    let faces: [ModelFace]
    let boundary: [FaceMask]
    let occlusion: [FaceMask]
    let missing: Bool
    let contained: Bool
}

struct ModelChoice: Sendable {
    let model: BakedModel
    let weight: Int
}

struct ModelGroup: Sendable {
    let choices: [ModelChoice]
    let totalWeight: Int
    func choose(_ seed: UInt64) -> BakedModel {
        if choices.count == 1 { return choices[0].model }
        var value = Int(seed % UInt64(totalWeight))
        for choice in choices {
            if value < choice.weight { return choice.model }
            value -= choice.weight
        }
        return choices[0].model
    }
}

indirect enum ModelCondition: Sendable {
    case property(String,Set<String>)
    case all([ModelCondition])
    case any([ModelCondition])

    func matches(_ properties: [String:String]) -> Bool {
        switch self {
        case let .property(name,values): properties[name].map(values.contains) ?? false
        case let .all(conditions): conditions.allSatisfy { $0.matches(properties) }
        case let .any(conditions): conditions.contains { $0.matches(properties) }
        }
    }
}

struct ModelRule: Sendable {
    let condition: ModelCondition
    let group: ModelGroup
}

struct BlockModels: Sendable {
    let rules: [String:[ModelRule]]
    let multipart: Set<String>
    let quads: [ModelQuad]
    let fingerprint: Data

    func groups(for state: BlockState) -> [ModelGroup]? {
        guard let entries = rules[state.name] else { return nil }
        let matches = entries.filter { $0.condition.matches(state.properties) }.map(\.group)
        return matches.isEmpty ? nil : multipart.contains(state.name) ? matches : [matches[0]]
    }
}

struct RenderBlock: Sendable {
    let groups: [ModelGroup]
    let occlusion: [FaceMask]
    let boundary: [FaceMask]
    let doubleSidedBoundary: [FaceMask]
    let kind: UInt32
    let tint: UInt32
    let water: Bool
    let fallback: BlockMaterial?
    let approximate: Bool
    let contained: Bool
    var isAir: Bool { groups.isEmpty && fallback == nil }

    static let air = RenderBlock(groups: [],occlusion: Array(repeating: FaceMask(),count: 6),
        boundary: Array(repeating: FaceMask(),count: 6),kind: 0,tint: 0xffffffff,water: false,fallback: nil,approximate: false)

    init(state: BlockState,materials: MaterialLibrary) {
        if state.isAir || state.isOmitted || (materials.objects?.block(state) != nil && state.name != "minecraft:bell") {
            self = .air; return
        }
        let material = materials.material(state)
        kind = material.kind; tint = state.name == "minecraft:grass_block" ? MaterialLibrary.grassTint : material.tint; water = ["minecraft:water","minecraft:bubble_column"].contains(state.name)
        if !water, state.name != "minecraft:lava",
           let groups = materials.models?.groups(for: state), groups.contains(where: { $0.choices.contains(where: { !$0.model.faces.isEmpty }) }) {
            self.groups = groups; fallback = nil
            contained = groups.allSatisfy { $0.choices.allSatisfy { $0.model.contained } }
            var opaque = Array(repeating: FaceMask(),count: 6), bounds = opaque
            for group in groups {
                for face in 0..<6 {
                    let guaranteed = group.choices.reduce(FaceMask.full) { $0.intersection($1.model.occlusion[face]) }
                    opaque[face] = opaque[face].union(guaranteed)
                    let coverage = group.choices.reduce(FaceMask.full) { $0.intersection($1.model.boundary[face]) }
                    bounds[face] = bounds[face].union(coverage)
                }
            }
            occlusion = kind == 2 ? Array(repeating: FaceMask(),count: 6) : opaque
            boundary = bounds
            var backs = Array(repeating: FaceMask(),count: 6)
            for group in groups {
                for side in 0..<6 {
                    let guaranteed = group.choices.reduce(FaceMask.full) { mask,choice in
                        let coverage = choice.model.faces.filter { $0.doubleSided && $0.cull == side }
                            .reduce(FaceMask()) { $0.union($1.coverage) }
                        return mask.intersection(coverage)
                    }
                    backs[side] = backs[side].union(guaranteed)
                }
            }
            doubleSidedBoundary = backs
            approximate = groups.contains { $0.choices.contains { $0.model.missing } }
        } else {
            groups = []; fallback = material; contained = true
            occlusion = Array(repeating: material.isOpaque && FluidKind.of(state) == 0 ? .full : FaceMask(),count: 6)
            boundary = Array(repeating: material.isCross ? FaceMask() : .full,count: 6)
            doubleSidedBoundary = Array(repeating: kind == 1 && !material.isCross ? .full : FaceMask(),count: 6)
            approximate = !water && state.name != "minecraft:lava"
        }
    }

    private init(groups: [ModelGroup],occlusion: [FaceMask],boundary: [FaceMask],kind: UInt32,tint: UInt32,
                 water: Bool,fallback: BlockMaterial?,approximate: Bool) {
        self.doubleSidedBoundary = Array(repeating: FaceMask(),count: 6)
        self.groups = groups; self.occlusion = occlusion; self.boundary = boundary; self.kind = kind
        self.tint = tint; self.water = water; self.fallback = fallback; self.approximate = approximate; self.contained = true
    }
}

extension BlockModels {
    var propertyValues: [String: [String: Set<String>]] {
        func collect(_ condition: ModelCondition,into values: inout [String: Set<String>]) {
            switch condition {
            case .property(let name,let options): values[name,default: []].formUnion(options)
            case .all(let items),.any(let items): for item in items { collect(item,into: &values) }
            }
        }
        return rules.mapValues { rules in
            var values: [String: Set<String>] = [:]
            for rule in rules { collect(rule.condition,into: &values) }
            return values
        }
    }
}
