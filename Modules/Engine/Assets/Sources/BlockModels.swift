import Formats
import Foundation
import WorldModel
import simd

package struct ModelQuad: Sendable, Hashable {
    package let p0: SIMD4<Float>
    package let p1: SIMD4<Float>
    package let p2: SIMD4<Float>
    package let p3: SIMD4<Float>
    package let uv0: SIMD2<Float>
    package let uv1: SIMD2<Float>
    package let uv2: SIMD2<Float>
    package let uv3: SIMD2<Float>
    package init(
        p0: SIMD4<Float>, p1: SIMD4<Float>, p2: SIMD4<Float>, p3: SIMD4<Float>, uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>, uv3: SIMD2<Float>
    ) {
        self.p0 = p0
        self.p1 = p1
        self.p2 = p2
        self.p3 = p3
        self.uv0 = uv0
        self.uv1 = uv1
        self.uv2 = uv2
        self.uv3 = uv3
    }
}

package struct FaceMask: Sendable, Equatable {
    package var bits: SIMD4<UInt64> = .zero
    package static let full = FaceMask(bits: SIMD4(repeating: .max))
    package var isEmpty: Bool { bits == .zero }
    package func contains(_ other: Self) -> Bool { bits & other.bits == other.bits }
    package func union(_ other: Self) -> Self { Self(bits: bits | other.bits) }
    package func intersection(_ other: Self) -> Self { Self(bits: bits & other.bits) }
    package init(bits: SIMD4<UInt64> = .zero) {
        self.bits = bits
    }
}

package struct ModelFace: Sendable {
    package let coverage: FaceMask
    package let direction: Int
    package let lightCoordinates: [SIMD2<Float>]?
    package let cull: Int?
    package let shape: UInt32
    package var ambientCorners = SIMD4<UInt8>(0, 1, 2, 3)
    package let texture: UInt16
    package let tinted: Bool
    package var doubleSided = false
    package var translucent = false
    package var forceTranslucent = false
    package var overlay = false
    package init(
        shape: UInt32, texture: UInt16, direction: Int, cull: Int?, coverage: FaceMask, tinted: Bool, doubleSided: Bool = false, translucent: Bool = false,
        overlay: Bool = false, ambientCorners: SIMD4<UInt8> = SIMD4<UInt8>(0, 1, 2, 3), forceTranslucent: Bool? = nil,
        lightCoordinates: [SIMD2<Float>]? = nil
    ) {
        self.shape = shape
        self.texture = texture
        self.direction = direction
        self.cull = cull
        self.coverage = coverage
        self.tinted = tinted
        self.doubleSided = doubleSided
        self.translucent = translucent
        self.forceTranslucent = forceTranslucent ?? translucent
        self.overlay = overlay
        self.ambientCorners = ambientCorners
        self.lightCoordinates = lightCoordinates
    }
}

package struct BakedModel: Sendable {
    package let faces: [ModelFace]
    package let boundary: [FaceMask]
    package let occlusion: [FaceMask]
    package let missing: Bool
    package let contained: Bool
    package let nativeOcclusion: [FaceMask]?
    package let ambientOcclusion: Bool
    package let approximateLighting: Bool
    package init(
        faces: [ModelFace], boundary: [FaceMask], occlusion: [FaceMask], missing: Bool, contained: Bool, nativeOcclusion: [FaceMask]? = nil,
        ambientOcclusion: Bool = true, approximateLighting: Bool = false
    ) {
        self.faces = faces
        self.boundary = boundary
        self.occlusion = occlusion
        self.missing = missing
        self.contained = contained
        self.nativeOcclusion = nativeOcclusion
        self.ambientOcclusion = ambientOcclusion
        self.approximateLighting = approximateLighting
    }
}

package struct ModelChoice: Sendable {
    package let model: BakedModel
    package let weight: Int
    package init(model: BakedModel, weight: Int) {
        self.model = model
        self.weight = weight
    }
}

package struct ModelGroup: Sendable {
    package let choices: [ModelChoice]
    package let totalWeight: Int
    package func choose(_ seed: UInt64) -> BakedModel {
        if choices.count == 1 { return choices[0].model }
        var value = Int(seed % UInt64(totalWeight))
        for choice in choices {
            if value < choice.weight { return choice.model }
            value -= choice.weight
        }
        return choices[0].model
    }
    package init(choices: [ModelChoice], totalWeight: Int) {
        self.choices = choices
        self.totalWeight = totalWeight
    }
}

package indirect enum ModelCondition: Sendable {
    case property(String, Set<String>)
    case all([ModelCondition])
    case any([ModelCondition])

    package func matches(_ properties: [String: String]) -> Bool {
        switch self {
        case .property(let name, let values): properties[name].map(values.contains) ?? false
        case .all(let conditions): conditions.allSatisfy { $0.matches(properties) }
        case .any(let conditions): conditions.contains { $0.matches(properties) }
        }
    }
}

package struct ModelRule: Sendable {
    package let condition: ModelCondition
    package let group: ModelGroup
    package init(condition: ModelCondition, group: ModelGroup) {
        self.condition = condition
        self.group = group
    }
}

package struct BlockModels: Sendable {
    package let rules: [String: [ModelRule]]
    package let multipart: Set<String>
    package let quads: [ModelQuad]
    package let fingerprint: Data

    package func groups(for state: BlockState) -> [ModelGroup]? {
        resolution(for: state).groups
    }

    package func resolution(for state: BlockState) -> (groups: [ModelGroup]?, ambiguous: Bool) {
        guard let entries = rules[state.name] else { return (nil, false) }
        let matches = entries.filter { $0.condition.matches(state.properties) }.map(\.group)
        if multipart.contains(state.name) { return (matches, false) }
        return (matches.count == 1 ? matches : nil, matches.count > 1)
    }
    package init(rules: [String: [ModelRule]], multipart: Set<String>, quads: [ModelQuad], fingerprint: Data) {
        self.rules = rules
        self.multipart = multipart
        self.quads = quads
        self.fingerprint = fingerprint
    }
}

package struct RenderBlock: Sendable {
    package let groups: [ModelGroup]
    package let occlusion: [FaceMask]
    package let boundary: [FaceMask]
    package let doubleSidedBoundary: [FaceMask]
    package let emitsBackFaces: Bool
    package let kind: MaterialKind
    package let tint: UInt32
    package let water: Bool
    package let fallback: BlockMaterial?
    package let approximate: Bool
    package let contained: Bool
    package let surfaceRule: BlockRenderRule?
    package let surface: BlockSurface
    package let joinDirections: UInt8
    package private(set) var fluidSolid: Bool?
    package private(set) var fluidMotionBlocking: Bool?
    package private(set) var luminance: UInt8?
    package private(set) var ambiguousModel = false
    package var isAir: Bool { groups.isEmpty && fallback == nil }

    package static let air = RenderBlock(
        groups: [], occlusion: Array(repeating: FaceMask(), count: 6),
        boundary: Array(repeating: FaceMask(), count: 6), kind: .opaque, tint: 0xffff_ffff, water: false, fallback: nil, approximate: false)

    package init(state: BlockState, materials: MaterialLibrary, leafBackFaces: Bool = false) {
        let display = LegacyBlockContext.displayState(state)
        let state = display ?? state
        let properties = state.isAir ? (solid: false, luminance: UInt8(0), motionBlocking: Optional(false)) : materials.surfaceRules?.renderProperties(state)
        let fluidSolid = properties?.solid
        defer { fluidMotionBlocking = properties?.motionBlocking }
        if state.isAir || state.isOmitted || (materials.objects?.block(state) != nil && state.name != "minecraft:bell") {
            self = .air
            self.fluidSolid = fluidSolid
            self.luminance = properties?.luminance
            return
        }
        let resolution = materials.models?.resolution(for: state)
        let modelGroups = resolution?.groups
        let emptyPlant =
            state.name == "minecraft:pitcher_crop" && state.properties["half"] == "upper" && ["0", "1", "2"].contains(state.properties["age"] ?? "")
        if !["minecraft:water", "minecraft:bubble_column", "minecraft:lava"].contains(state.name), let modelGroups,
            modelGroups.allSatisfy({ $0.choices.allSatisfy { $0.model.faces.isEmpty && (!$0.model.missing || emptyPlant) } })
        {
            self = .air
            self.fluidSolid = fluidSolid
            self.luminance = properties?.luminance
            return
        }
        self.fluidSolid = fluidSolid
        self.luminance = properties?.luminance
        self.ambiguousModel = resolution?.ambiguous ?? false
        let material = materials.material(state)
        let rule = materials.surfaceRules?.rules[state.name]
        surfaceRule = rule
        surface = material.surface
        let emitsBackFaces = rule == nil || (leafBackFaces && material.surface == .cutoutMipped && BlockTraits(state, guide: materials.guide).leaves)
        self.emitsBackFaces = emitsBackFaces
        joinDirections = rule?.joinDirections(state) ?? (material.kind == .translucent ? 63 : 0)
        kind = material.kind
        tint = state.name == "minecraft:grass_block" ? MaterialLibrary.grassTint : material.tint
        water = ["minecraft:water", "minecraft:bubble_column"].contains(state.name)
        if !water, state.name != "minecraft:lava",
            let groups = modelGroups, groups.contains(where: { $0.choices.contains(where: { !$0.model.faces.isEmpty }) })
        {
            self.groups = groups
            fallback = nil
            contained = groups.allSatisfy { $0.choices.allSatisfy { $0.model.contained } }
            var opaque = Array(repeating: FaceMask(), count: 6)
            var bounds = opaque
            for group in groups {
                for face in 0..<6 {
                    let guaranteed = group.choices.reduce(FaceMask.full) {
                        $0.intersection(rule == nil ? $1.model.occlusion[face] : ($1.model.nativeOcclusion ?? $1.model.boundary)[face])
                    }
                    opaque[face] = opaque[face].union(guaranteed)
                    let coverage = group.choices.reduce(FaceMask.full) { $0.intersection($1.model.boundary[face]) }
                    bounds[face] = bounds[face].union(coverage)
                }
            }
            occlusion =
                rule.map { $0.canOcclude ? opaque : Array(repeating: FaceMask(), count: 6) }
                ?? (kind == .translucent ? Array(repeating: FaceMask(), count: 6) : opaque)
            boundary = bounds
            var backs = Array(repeating: FaceMask(), count: 6)
            for group in groups {
                for side in 0..<6 {
                    let guaranteed = group.choices.reduce(FaceMask.full) { mask, choice in
                        let coverage = choice.model.faces.filter {
                            emitsBackFaces && $0.doubleSided && $0.cull == side && (rule == nil || !$0.forceTranslucent)
                        }.reduce(FaceMask()) { $0.union($1.coverage) }
                        return mask.intersection(coverage)
                    }
                    backs[side] = backs[side].union(guaranteed)
                }
            }
            doubleSidedBoundary = backs
            approximate = display != nil || groups.contains { $0.choices.contains { $0.model.missing } }
        } else {
            groups = []
            fallback = material
            contained = true
            occlusion = Array(repeating: (rule?.canOcclude ?? material.isOpaque) && FluidKind.of(state) == 0 ? .full : FaceMask(), count: 6)
            boundary = Array(repeating: material.isCross ? FaceMask() : .full, count: 6)
            doubleSidedBoundary = Array(repeating: emitsBackFaces && kind == .cutout && !material.isCross ? .full : FaceMask(), count: 6)
            approximate = display != nil || !water && state.name != "minecraft:lava"
        }
    }

    private init(
        groups: [ModelGroup], occlusion: [FaceMask], boundary: [FaceMask], kind: MaterialKind, tint: UInt32,
        water: Bool, fallback: BlockMaterial?, approximate: Bool
    ) {
        self.doubleSidedBoundary = Array(repeating: FaceMask(), count: 6)
        self.emitsBackFaces = true
        self.surfaceRule = nil
        self.surface = .legacy(kind)
        self.joinDirections = 0
        self.fluidSolid = false
        self.luminance = 0
        self.groups = groups
        self.occlusion = occlusion
        self.boundary = boundary
        self.kind = kind
        self.tint = tint
        self.water = water
        self.fallback = fallback
        self.approximate = approximate
        self.contained = true
    }

    package func surface(for face: ModelFace) -> BlockSurface {
        if face.forceTranslucent { return .translucent }
        if face.overlay, surfaceRule != nil { return .cutoutMipped }
        if surfaceRule != nil { return surface }
        return face.translucent ? .translucent : surface
    }
}

extension BlockModels {
    package var propertyValues: [String: [String: Set<String>]] {
        func collect(_ condition: ModelCondition, into values: inout [String: Set<String>]) {
            switch condition {
            case .property(let name, let options): values[name, default: []].formUnion(options)
            case .all(let items), .any(let items): for item in items { collect(item, into: &values) }
            }
        }
        return rules.mapValues { rules in
            var values: [String: Set<String>] = [:]
            for rule in rules { collect(rule.condition, into: &values) }
            return values
        }
    }
}
