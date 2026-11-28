import Foundation
import Minecraft
import WorldModel
import simd

struct DragonPose {
    let angle: Float
    let bob: Float
    let sitting: Bool

    init(flap: Float, sitting: Bool) {
        angle = flap * 6.2831855
        let wave = Float(sin(Double(angle - 1)) + 1)
        bob = (wave * wave + wave * 2) * 0.05
        self.sitting = sitting
    }

    func parameters(_ rest: [Float], part: EntityPartMotion.DragonPart) -> [Float] {
        var result = rest
        var position: SIMD3<Float>?
        var rotation = SIMD3<Float>.zero
        switch part {
        case .root:
            position = SIMD3(0, (bob - 2) * 16, -32)
            rotation.x = bob * 2 * .pi / 180
        case .neck(let index):
            position = neckPosition(index)
            rotation.x = neckPitch(index)
        case .head:
            position = neckPosition(5)
            rotation.x = sitting ? .pi / 4 : 0
        case .jaw:
            rotation.x = Float(sin(Double(angle)) + 1) * 0.2
        case .wing(let left):
            rotation = SIMD3(0.125 - Float(cos(Double(angle))) * 0.2, left ? -0.25 : 0.25, -Float(sin(Double(angle)) + 0.125) * 0.8 * (left ? 1 : -1))
        case .wingTip(let left):
            rotation.z = Float(sin(Double(angle + 2)) + 0.5) * 0.75 * (left ? 1 : -1)
        case .leg(let hind, let segment):
            switch segment {
            case 0: rotation.x = (hind ? 1 : 1.3) + bob * 0.1
            case 1: rotation.x = hind ? 0.5 + bob * 0.1 : -0.5 - bob * 0.1
            default: rotation.x = 0.75 + bob * 0.1
            }
        case .tail(let index):
            var point = SIMD3<Float>(0, 10, 60)
            var pitch: Float = 0
            for segment in 0...index {
                pitch += MinecraftMath.sine(Float(segment) * 0.45 + angle) * 0.05
                if segment == index { break }
                point.y += MinecraftMath.sine(pitch) * 10
                point.z += MinecraftMath.cosine(pitch) * 10
            }
            position = point
            rotation = SIMD3(pitch, .pi, 0)
        }
        if let position { for axis in 0..<3 { result[axis] = position[axis] } }
        for axis in 0..<3 { result[axis + 3] = rotation[axis] }
        return result
    }

    private func neckPitch(_ index: Int) -> Float {
        Float(cos(Double(Float(index) * 0.45 + angle))) * 0.15 + (sitting ? Float(index) * (.pi / 180) * 1.5 * 5 : 0)
    }

    private func neckPosition(_ count: Int) -> SIMD3<Float> {
        var point = SIMD3<Float>(0, 20, -12)
        for index in 0..<count {
            let pitch = neckPitch(index)
            point.y += MinecraftMath.sine(pitch) * 10
            point.z -= MinecraftMath.cosine(pitch) * 10
        }
        return point
    }

    static func component(_ name: String) -> EntityPartMotion.DragonPart? {
        if name.isEmpty { return .root }
        if name == "head" { return .head }
        if name == "jaw" { return .jaw }
        if name.hasPrefix("neck_"), let index = Int(name.dropFirst(5)) { return .neck(index) }
        if name.hasPrefix("tail_"), let index = Int(name.dropFirst(5)) { return .tail(index) }
        for side in ["left", "right"] {
            if name == side + "_wing" { return .wing(left: side == "left") }
            if name == side + "_wing_tip" { return .wingTip(left: side == "left") }
            for end in ["front", "hind"] {
                let base = side + "_" + end
                if let segment = [base + "_leg", base + "_leg_tip", base + "_foot"].firstIndex(of: name) {
                    return .leg(hind: end == "hind", segment: segment)
                }
            }
        }
        return nil
    }
}
