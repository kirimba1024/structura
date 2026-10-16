import Foundation
import WorldModel

package struct AtmosphereState: Sendable {
    package let dimension: DimensionAtmosphere
    package var sky: SIMD3<Float>
    package var fog: SIMD3<Float>
    package var cloud: SIMD4<Float>
    package let sunrise: SIMD4<Float>
    package let sunAngle: Float
    package let moonAngle: Float
    package let starAngle: Float
    package let stars: Float
    package let rain: Float
    package let thunder: Float
    package let skyFactor: Float
    package let skyLight: SIMD3<Float>
    package let ambient: SIMD3<Float>
    package let blockTint: SIMD3<Float>
    package let modern: Bool
    package let fogStart: Float
    package let fogEnd: Float

    package init(resources: AtmosphereResources, dimension id: String, biome: String?, time: Int, world: WorldEnvironment?, weather: Bool) {
        let dimension = resources.dimensions[id] ?? DimensionAtmosphere.builtin(id)
        self.dimension = dimension
        modern = resources.modernLightmap
        let t = Float((time % 24000 + 24000) % 24000)
        var fraction = t / 24000 - 0.25
        fraction -= floor(fraction)
        let angle = (fraction * 2 + (1 - cos(fraction * Float.pi)) * 0.5) / 3 * 2 * Float.pi
        let day = min(1, max(0, cos(angle) * 2 + 0.5))
        var attributes = dimension.attributes
        if let biome, let values = resources.biomes[biome]?.attributes { attributes.merge(values) { _, new in new } }
        func value(_ name: String, _ fallback: SIMD4<Float>, timeline: Bool = true) -> SIMD4<Float> {
            let base = attributes[name] ?? fallback
            guard timeline, dimension.sky == .overworld, let track = resources.day[name], let timed = track.value(at: t) else { return base }
            switch track.modifier {
            case "multiply": return base * timed
            case "add": return base + timed
            case "maximum": return SIMD4(max(base.x, timed.x), max(base.y, timed.y), max(base.z, timed.z), max(base.w, timed.w))
            default: return timed
            }
        }
        func rgb(_ value: SIMD4<Float>) -> SIMD3<Float> { SIMD3(value.x, value.y, value.z) }
        let rain: Float = weather && dimension.sky == .overworld && world?.raining == true ? 1 : 0
        let thunder: Float = rain > 0 && world?.thundering == true ? 1 : 0
        self.rain = rain
        self.thunder = thunder
        let skyBase = SIMD4<Float>(0.4706, 0.6549, 1, 1)
        let fogBase: SIMD4<Float>
        switch dimension.sky {
        case .nether: fogBase = SIMD4(0.2, 0.0314, 0.0314, 1)
        case .end: fogBase = SIMD4(0.0941, 0.0745, 0.0941, 1)
        case .unknown: fogBase = SIMD4(0.25, 0.25, 0.25, 1)
        default: fogBase = SIMD4(0.7529, 0.8471, 1, 1)
        }
        let hasTimeline = !resources.day.isEmpty && dimension.sky == .overworld
        sky = rgb(value("sky_color", skyBase)) * (hasTimeline ? 1 : day)
        fog = rgb(value("fog_color", fogBase)) * (hasTimeline || dimension.sky != .overworld ? 1 : day * 0.94 + 0.06)
        cloud = value("cloud_color", SIMD4(1, 1, 1, 0.8))
        if !hasTimeline {
            cloud *= SIMD4(repeating: day * 0.9 + 0.1)
            cloud.w = 0.8
        }
        func weatherColor(_ color: SIMD3<Float>, rainScale: Float) -> SIMD3<Float> {
            let gray = color.x * 0.3 + color.y * 0.59 + color.z * 0.11
            let wet = color + (SIMD3(repeating: gray * 0.6) - color) * rain * rainScale
            return wet * (1 - thunder * 0.75)
        }
        sky = weatherColor(sky, rainScale: 0.75)
        fog = weatherColor(fog, rainScale: 0.5)
        let wetCloud = weatherColor(rgb(cloud), rainScale: 0.95)
        cloud = SIMD4(wetCloud, cloud.w)
        sunAngle = value("sun_angle", SIMD4(repeating: angle * 180 / Float.pi)).x * Float.pi / 180
        moonAngle = value("moon_angle", SIMD4(repeating: angle * 180 / Float.pi + 180)).x * Float.pi / 180
        starAngle = value("star_angle", SIMD4(repeating: angle * 180 / Float.pi)).x * Float.pi / 180
        let star = max(0, min(1, 1 - (cos(angle) * 2 + 0.25)))
        let starBase: Float = resources.day["star_brightness"] == nil ? star * star * 0.5 : 0
        stars = dimension.sky == .overworld ? value("star_brightness", SIMD4(repeating: starBase)).x * (1 - rain) : 0
        let glow = max(0, 1 - abs(cos(angle)) / 0.4)
        sunrise = value("sunrise_sunset_color", SIMD4(0.8, 0.35, 0.15, glow * glow))
        let skyDefault = max(0, min(1, cos(angle) * 2 + 0.2)) * 0.8 + 0.2
        let skyBaseFactor: Float = resources.day["sky_light_factor"] == nil ? skyDefault : 1
        skyFactor = value("sky_light_factor", SIMD4(repeating: dimension.hasSkylight ? skyBaseFactor : 0)).x * (1 - rain * 0.3125) * (1 - thunder * 0.3125)
        let skyTint: Float = modern ? 1 : skyDefault * 0.65 + 0.35
        skyLight = rgb(value("sky_light_color", SIMD4(skyTint, skyTint, 1, 1)))
        blockTint = rgb(value("block_light_tint", SIMD4(1, 216.0 / 255, 140.0 / 255, 1), timeline: false))
        let ambientBase: SIMD4<Float> =
            dimension.sky == .nether
            ? SIMD4(48.0 / 255, 40.0 / 255, 33.0 / 255, 1)
            : dimension.sky == .end ? SIMD4(63.0 / 255, 71.0 / 255, 63.0 / 255, 1) : SIMD4(10.0 / 255, 10.0 / 255, 10.0 / 255, 1)
        ambient = rgb(value("ambient_light_color", ambientBase, timeline: false))
        let defaultEnd: Float = dimension.sky == .nether ? 96 : 512
        fogEnd = max(16, value("fog_end_distance", SIMD4(repeating: defaultEnd), timeline: false).x * (1 - rain * 0.5) * (1 - thunder * 0.25))
        fogStart = min(fogEnd - 1, max(0, value("fog_start_distance", SIMD4(repeating: dimension.sky == .nether ? 10 : fogEnd * 0.75), timeline: false).x))
    }

    package func lightmap(brightness: Float = 0.5) -> [SIMD4<Float>] {
        func curve(_ level: Float) -> Float { level / (4 - 3 * level) }
        return (0..<256).map { index in
            let b = Float(index & 15) / 15
            let s = Float(index >> 4) / 15
            let block = curve(b) * 1.4
            let sky = curve(s) * skyFactor
            let color: SIMD3<Float>
            if modern {
                let factor = 0.9 * (2 * b - 1) * (2 * b - 1)
                let tint = blockTint + (SIMD3(repeating: 1) - blockTint) * factor
                color = ambient + skyLight * sky + tint * block
            } else {
                let brightness = (dimension.ambient + (1 - dimension.ambient) * curve(b)) * 1.4
                var legacy = SIMD3(brightness, brightness * ((brightness * 0.6 + 0.4) * 0.6 + 0.4), brightness * (brightness * brightness * 0.6 + 0.4))
                if dimension.sky == .end {
                    legacy = legacy * 0.75 + SIMD3(0.99, 1.12, 1) * 0.25
                } else {
                    legacy = (legacy + skyLight * (dimension.ambient + (1 - dimension.ambient) * curve(s)) * skyFactor) * 0.96 + SIMD3(repeating: 0.03)
                }
                color = legacy
            }
            var clamped = SIMD3(min(1, max(0, color.x)), min(1, max(0, color.y)), min(1, max(0, color.z)))
            let adjusted: SIMD3<Float>
            if modern {
                let peak = max(clamped.x, clamped.y, clamped.z)
                adjusted = peak > 0 ? clamped * ((1 - pow(1 - peak, 4)) / peak) : .zero
            } else {
                adjusted = SIMD3(1 - pow(1 - clamped.x, 4), 1 - pow(1 - clamped.y, 4), 1 - pow(1 - clamped.z, 4))
            }
            clamped += (adjusted - clamped) * min(1, max(0, brightness))
            if !modern { clamped = clamped * 0.96 + SIMD3(repeating: 0.03) }
            return SIMD4(pow(clamped.x, 2.2), pow(clamped.y, 2.2), pow(clamped.z, 2.2), 1)
        }
    }
}
