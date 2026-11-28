import Foundation
import simd

package struct EntityPartTransform: Codable, Hashable, Sendable {
    package let x: SIMD4<Float>
    package let y: SIMD4<Float>
    package let z: SIMD4<Float>
    package static let identity = Self(matrix_identity_float4x4)

    package init(_ matrix: simd_float4x4) {
        let rows = matrix.transpose
        x = rows.columns.0
        y = rows.columns.1
        z = rows.columns.2
    }

    package var matrix: simd_float4x4 { simd_float4x4(x, y, z, SIMD4(0, 0, 0, 1)).transpose }
    package func point(_ value: SIMD3<Float>) -> SIMD3<Float> {
        let point = SIMD4(value, 1)
        return SIMD3(simd_dot(x, point), simd_dot(y, point), simd_dot(z, point))
    }
    package var valid: Bool { [x, y, z].allSatisfy { row in (0..<4).allSatisfy { row[$0].isFinite && abs(row[$0]) <= 1_048_576 } } }

    package static func local(_ values: [Float]) -> simd_float4x4 {
        local(
            translation: SIMD3(values[0], values[1], values[2]), rotation: SIMD3(values[3], values[4], values[5]), scale: SIMD3(values[6], values[7], values[8])
        )
    }

    package static func local(translation: SIMD3<Float>, rotation: SIMD3<Float>, scale: SIMD3<Float>) -> simd_float4x4 {
        let rx = simd_float4x4(simd_quatf(angle: rotation.x, axis: SIMD3(1, 0, 0)))
        let ry = simd_float4x4(simd_quatf(angle: rotation.y, axis: SIMD3(0, 1, 0)))
        let rz = simd_float4x4(simd_quatf(angle: rotation.z, axis: SIMD3(0, 0, 1)))
        var offset = matrix_identity_float4x4
        offset.columns.3 = SIMD4(translation, 1)
        return offset * rz * ry * rx * simd_float4x4(diagonal: SIMD4(scale, 1))
    }
}

package struct EntityPartMotion: Hashable, Sendable {
    package struct Billboard: Codable, Hashable, Sendable {
        package enum Mode: String, Codable, Sendable { case fixed, vertical, horizontal, center }
        package enum Color: String, Codable, Sendable { case experienceOrb }
        package let mode: Mode
        package let yaw: Float
        package let pitch: Float
        package let color: Color?
        package init(mode: Mode, yaw: Float, pitch: Float, color: Color? = nil) {
            self.mode = mode
            self.yaw = yaw
            self.pitch = pitch
            self.color = color
        }
        package var valid: Bool { yaw.isFinite && pitch.isFinite && abs(yaw) <= 1_048_576 && abs(pitch) <= 1_048_576 }
    }
    package struct Root: Hashable, Sendable {
        package let basis: EntityPartTransform
        package let inverseBasis: EntityPartTransform
        package let neutral: EntityPartTransform
        package init(basis: simd_float4x4, neutral: simd_float4x4) {
            self.basis = EntityPartTransform(basis)
            inverseBasis = EntityPartTransform(basis.inverse)
            self.neutral = EntityPartTransform(neutral)
        }
        package func placed(_ matrix: simd_float4x4) -> Self {
            Self(basis: matrix * basis.matrix, neutral: matrix * neutral.matrix)
        }
        package var valid: Bool { basis.valid && inverseBasis.valid && neutral.valid }
    }
    package enum Visibility: Int, Hashable, Sendable { case frogCroak, armadilloBody, armadilloShell, armadilloRear }
    package enum DragonPart: Hashable, Sendable {
        case root, head, jaw
        case neck(Int)
        case tail(Int)
        case wing(left: Bool)
        case wingTip(left: Bool)
        case leg(hind: Bool, segment: Int)

        var valid: Bool {
            switch self {
            case .neck(let index): (0..<5).contains(index)
            case .tail(let index): (0..<12).contains(index)
            case .leg(_, let segment): (0..<3).contains(segment)
            default: true
            }
        }
    }
    package enum Program: Hashable, Sendable {
        case witherTail, endermanLimb, crystalOuter, crystalInner, crystalCore
        case dragon(DragonPart, sitting: Bool)

        var valid: Bool {
            if case .dragon(let part, _) = self { return part.valid }
            return true
        }
    }
    package struct Channel: Hashable, Sendable {
        package static let squidPulse = 4
        package static let tickSine = 5
        package let component: Int
        package let offset: Float
        package let amplitude: Float
        package let frequency: Float
        package let phase: Float
        package let waveform: Int
        package let absolute: Bool

        package init(_ component: Int, offset: Float = 0, amplitude: Float, frequency: Float, phase: Float = 0, waveform: Int = 0, absolute: Bool = false) {
            self.component = component
            self.offset = offset
            self.amplitude = amplitude
            self.frequency = frequency
            self.phase = phase
            self.waveform = waveform
            self.absolute = absolute
        }
        var valid: Bool {
            (0..<9).contains(component) && (0...Self.tickSine).contains(waveform)
                && [offset, amplitude, frequency, phase].allSatisfy { $0.isFinite && abs($0) <= 65_536 }
        }
    }

    package struct Joint: Hashable, Sendable {
        package let parent: EntityPartTransform
        package let inverseRest: EntityPartTransform
        package let translation: SIMD3<Float>
        package let rotation: SIMD3<Float>
        package let scale: SIMD3<Float>
        package let channels: [Channel]
        package let walk: [Channel]
        package let clips: [String: EntityAnimationTrack]
        package let animationRest: [Float]
        package let savedVisible: Bool
        package let visibility: Visibility?
        package let program: Program?

        package init(
            parent: simd_float4x4, rest: [Float], channels: [Channel], walk: [Channel] = [],
            clips: [String: EntityAnimationTrack] = [:], animationRest: [Float]? = nil,
            savedVisible: Bool = true, visibility: Visibility? = nil, program: Program? = nil
        ) {
            self.parent = EntityPartTransform(parent)
            inverseRest = EntityPartTransform((parent * EntityPartTransform.local(rest)).inverse)
            translation = SIMD3(rest[0], rest[1], rest[2])
            rotation = SIMD3(rest[3], rest[4], rest[5])
            scale = SIMD3(rest[6], rest[7], rest[8])
            self.channels = channels
            self.walk = walk
            self.clips = clips
            self.animationRest = animationRest ?? rest
            self.savedVisible = savedVisible
            self.visibility = visibility
            self.program = program
        }
        var valid: Bool {
            parent.valid && inverseRest.valid
                && [translation, rotation, scale].allSatisfy { v in (0..<3).allSatisfy { v[$0].isFinite && abs(v[$0]) <= 65_536 } }
                && channels.count <= 16 && channels.allSatisfy(\.valid) && walk.count <= 16 && walk.allSatisfy(\.valid)
                && clips.count <= 128 && clips.values.allSatisfy(\.valid)
                && animationRest.count == 9 && animationRest.allSatisfy { $0.isFinite && abs($0) <= 65_536 }
                && program?.valid != false
        }
        var byteCount: Int {
            MemoryLayout<Self>.stride + (channels.count + walk.count) * MemoryLayout<Channel>.stride
                + animationRest.count * MemoryLayout<Float>.stride
                + clips.values.reduce(0) { total, clip in
                    total + clip.channels.reduce(0) { $0 + $1.frames.count * (MemoryLayout<EntityAnimationDefinition.Keyframe>.stride + 12) }
                }
        }
    }

    package let joints: [Joint]
    package let placement: EntityPartTransform
    package let inversePlacement: EntityPartTransform
    package let phaseTicks: Double
    package let deathAngle: Float
    package let root: Root?
    package let billboard: Billboard?
    package var visibleAtRest: Bool { joints.allSatisfy { $0.visibility == nil || $0.savedVisible } }
    package var hasColorAnimation: Bool { billboard?.color != nil }
    package var hasIdleAnimation: Bool {
        hasColorAnimation
            || joints.contains {
                if case .dragon = $0.program { return true }
                return !$0.channels.isEmpty || $0.program == .witherTail || $0.clips["idle"]?.channels.isEmpty == false
            }
    }

    package init(
        joints: [Joint], placement: simd_float4x4 = matrix_identity_float4x4, phaseTicks: Double = 0, deathAngle: Float = 0, root: Root? = nil,
        billboard: Billboard? = nil
    ) {
        self.joints = joints
        self.placement = EntityPartTransform(placement)
        inversePlacement = EntityPartTransform(placement.inverse)
        self.phaseTicks = phaseTicks
        self.deathAngle = deathAngle
        self.root = root
        self.billboard = billboard
    }

    package init(pivot: SIMD3<Float>, axis: SIMD3<Float>, amplitude: Float) {
        var parent = simd_float4x4(simd_quatf(from: SIMD3<Float>(1, 0, 0), to: simd_normalize(axis)))
        parent.columns.3 = SIMD4(pivot, 1)
        self.init(joints: [
            Joint(
                parent: parent, rest: [0, 0, 0, 0, 0, 0, 1, 1, 1],
                channels: [Channel(3, amplitude: amplitude, frequency: 0.067)])
        ])
    }

    package func placed(_ matrix: simd_float4x4, root: Root? = nil) -> Self {
        Self(
            joints: joints, placement: matrix * placement.matrix, phaseTicks: phaseTicks, deathAngle: deathAngle, root: root ?? self.root?.placed(matrix),
            billboard: billboard)
    }
    package func appending(_ joint: Joint) -> Self {
        Self(joints: joints + [joint], placement: placement.matrix, phaseTicks: phaseTicks, deathAngle: deathAngle, root: root, billboard: billboard)
    }
    package func visibility(_ rule: Visibility, saved: Bool) -> Self {
        appending(Joint(parent: matrix_identity_float4x4, rest: [0, 0, 0, 0, 0, 0, 1, 1, 1], channels: [], savedVisible: saved, visibility: rule))
    }
    package func translated(_ offset: SIMD3<Float>) -> Self {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(offset, 1)
        return placed(matrix)
    }
    package var valid: Bool {
        (!joints.isEmpty || billboard != nil) && joints.count <= 32 && joints.allSatisfy(\.valid) && placement.valid && inversePlacement.valid
            && phaseTicks.isFinite && abs(phaseTicks) <= 65_536
            && deathAngle.isFinite && abs(deathAngle) <= .pi && root?.valid != false && billboard?.valid != false
    }
    package var byteCount: Int { MemoryLayout<Self>.stride + joints.reduce(0) { $0 + $1.byteCount } }
}
