import Foundation
import WorldModel
import simd

enum EntityHeadAim {
    static func aim(
        _ entity: WorldEntity, appearance: EntityAppearance, basis: simd_float4x4, vehicleYaw: Float?,
        to target: SIMD3<Double>, range: ClosedRange<Double>
    ) -> SIMD2<Double>? {
        struct Sample {
            let yaw: Double
            let error: Double
            let forward: Double
            let down: Double
        }
        let named = NamedEntityPose.invertsLook(entity.data)
        func sample(_ yaw: Double) -> Sample? {
            let body = vehicleYaw.map { RidingPose.bodyYaw(Float(yaw), vehicleYaw: $0) } ?? (entity.id == "minecraft:shulker" ? 0 : Float(yaw))
            let world = appearance.placement(yaw: body).matrix(basis)
            let delta = target - entity.position - SIMD3<Double>(SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z))
            let length = simd_length(delta)
            guard length.isFinite, length > 0.05 else { return nil }
            let angle =
                entity.id == "minecraft:shulker"
                ? Float(yaw) * .pi / 180
                : EntityHeadPose.yaw(0, data: entity.data, relative: RidingPose.wrapped(Float(yaw) - body), inverted: named)
            func projection(_ local: SIMD4<Float>) -> Double {
                let vector = world * local
                return simd_dot(delta, simd_normalize(SIMD3<Double>(SIMD3(vector.x, vector.y, vector.z)))) / length
            }
            return Sample(
                yaw: yaw, error: projection(SIMD4(cos(angle), 0, -sin(angle), 0)),
                forward: projection(SIMD4(-sin(angle), 0, -cos(angle), 0)), down: projection(SIMD4(0, 1, 0, 0)))
        }
        let inverted = named && !EntityModelParts.isHorse(entity.data)
        var result: SIMD2<Double>?
        var distance = Double.infinity
        func accept(_ value: Sample) {
            guard abs(value.error) < 0.000002, value.forward >= -0.000002 else { return }
            let pitch = atan2(value.down, max(0, value.forward)) * 180 / .pi * (inverted ? -1 : 1)
            guard pitch >= range.lowerBound - 0.0002, pitch <= range.upperBound + 0.0002 else { return }
            let change = abs(Double(RidingPose.wrapped(Float(value.yaw) - entity.yaw)))
            if change < distance {
                distance = change
                result = SIMD2(value.yaw, min(range.upperBound, max(range.lowerBound, pitch)))
            }
        }
        func refine(_ first: Sample, _ second: Sample, error: (Sample) -> Double) {
            var left = first
            var right = second
            guard error(left) * error(right) < 0 else { return }
            for _ in 0..<28 {
                guard let next = sample((left.yaw + right.yaw) / 2) else { break }
                accept(next)
                if error(left) * error(next) <= 0 { right = next } else { left = next }
            }
        }
        if let current = sample(Double(entity.yaw)) { accept(current) }
        if result != nil { return result }
        var cuts = stride(from: -180.0, through: 180, by: 5).map { $0 }
        if let vehicleYaw {
            for offset: Float in [-180, -85, -50, 50, 85, 180] { cuts.append(Double(RidingPose.wrapped(vehicleYaw + offset))) }
        }
        cuts = Array(Set(cuts)).sorted()
        for cut in cuts { if let value = sample(cut) { accept(value) } }
        for (start, end) in zip(cuts, cuts.dropFirst()) where end - start > 0.0001 {
            guard let left = sample(start + 0.00002), let right = sample(end - 0.00002),
                let middle = sample((start + end) / 2)
            else { continue }
            accept(middle)
            if left.error * right.error < 0 {
                refine(left, right, error: { $0.error })
            } else if max(max(abs(left.error), abs(right.error)), abs(middle.error)) < 0.000002 {
                for boundary in [range.lowerBound, range.upperBound] {
                    let angle = boundary * .pi / 180 * (inverted ? -1 : 1)
                    refine(left, right, error: { $0.down * cos(angle) - $0.forward * sin(angle) })
                }
            } else if abs(middle.error) < min(abs(left.error), abs(right.error)) {
                var low = left.yaw
                var high = right.yaw
                for _ in 0..<28 {
                    let a = low + (high - low) * 0.38196601125
                    let b = high - (high - low) * 0.38196601125
                    guard let first = sample(a), let second = sample(b) else { break }
                    accept(first)
                    accept(second)
                    if abs(first.error) < abs(second.error) { high = b } else { low = a }
                }
            }
        }
        return result
    }
}
