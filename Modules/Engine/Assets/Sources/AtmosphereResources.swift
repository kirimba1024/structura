import CoreGraphics
import Formats
import Foundation
import ImageIO
import WorldModel

package enum SkyTexture: Int, CaseIterable, Sendable {
    case sun, fullMoon, waningGibbous, thirdQuarter, waningCrescent, newMoon, waxingCrescent, firstQuarter, waxingGibbous, clouds, rain, snow, end
}

package struct EnvironmentImage: Sendable {
    package let width: Int
    package let height: Int
    package let pixels: [UInt8]
    package init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

package enum SkyKind: Int, Sendable { case overworld, nether, end, unknown }

package struct DimensionAtmosphere: Sendable {
    package var sky: SkyKind
    package var cloudHeight: Float?
    package var hasSkylight: Bool
    package var ambient: Float
    package var attributes: [String: SIMD4<Float>] = [:]

    package static func builtin(_ id: String) -> Self {
        switch id {
        case "minecraft:overworld", "minecraft:overworld_caves": Self(sky: .overworld, cloudHeight: 192.33, hasSkylight: true, ambient: 0)
        case "minecraft:the_nether": Self(sky: .nether, cloudHeight: nil, hasSkylight: false, ambient: 0.1)
        case "minecraft:the_end": Self(sky: .end, cloudHeight: nil, hasSkylight: false, ambient: 0.25)
        default: Self(sky: .unknown, cloudHeight: nil, hasSkylight: false, ambient: 0)
        }
    }
}

package struct BiomeAtmosphere: Sendable {
    package let temperature: Float
    package let precipitation: Bool
    package let frozen: Bool
    package var attributes: [String: SIMD4<Float>]
    package init(temperature: Float, precipitation: Bool, frozen: Bool = false, attributes: [String: SIMD4<Float>] = [:]) {
        self.temperature = temperature
        self.precipitation = precipitation
        self.frozen = frozen
        self.attributes = attributes
    }

    private static let temperatureNoise = SimplexNoise(seed: 1234)
    private static let frozenNoise: [SimplexNoise] = {
        var random = LegacyRandom(seed: 3456)
        return (0..<3).map { _ in SimplexNoise(random: &random) }
    }()

    package static func altitudeNoise(x: Int, z: Int) -> Float {
        Float(temperatureNoise.value(Double(Float(x) / 8), Double(Float(z) / 8))) * 8
    }

    package func temperature(x: Int, z: Int) -> Float {
        guard frozen else { return temperature }
        let x = Double(x)
        let z = Double(z)
        let frozen = Self.frozenNoise.enumerated().reduce(Float(0)) { value, item in
            let scale = pow(0.5, Double(item.offset))
            return value + Float(item.element.value(x * 0.05 * scale, z * 0.05 * scale)) * Float(1 << item.offset) / 7
        }
        let detail = Float(SimplexNoise.biomeInfo.value(x * 0.2, z * 0.2))
        if frozen * 7 + detail < 0.3, SimplexNoise.biomeInfo.value(x * 0.09, z * 0.09) < 0.8 { return 0.2 }
        return temperature
    }
}

package struct EnvironmentTrack: Sendable {
    package struct Keyframe: Sendable {
        package let tick: Float
        package let value: SIMD4<Float>
    }
    package let period: Float
    package let frames: [Keyframe]
    package let modifier: String
    package let bezier: SIMD4<Float>?

    package func value(at time: Float) -> SIMD4<Float>? {
        guard period > 0, let first = frames.first, let last = frames.last else { return nil }
        guard frames.count > 1 else { return first.value }
        let tick = (time.truncatingRemainder(dividingBy: period) + period).truncatingRemainder(dividingBy: period)
        var left = last
        var right = first
        var begin = last.tick
        var end = first.tick + period
        var current = tick < first.tick ? tick + period : tick
        for i in 1..<frames.count where tick >= frames[i - 1].tick && tick < frames[i].tick {
            left = frames[i - 1]
            right = frames[i]
            begin = left.tick
            end = right.tick
            current = tick
            break
        }
        var fraction = min(1, max(0, (current - begin) / max(1, end - begin)))
        if let bezier {
            func curve(_ t: Float, _ a: Float, _ b: Float) -> Float { 3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t }
            var lower: Float = 0
            var upper: Float = 1
            for _ in 0..<12 {
                let t = (lower + upper) * 0.5
                if curve(t, bezier.x, bezier.z) < fraction { lower = t } else { upper = t }
            }
            fraction = curve((lower + upper) * 0.5, bezier.y, bezier.w)
        }
        return left.value + (right.value - left.value) * fraction
    }
}

package struct AtmosphereResources: Sendable {
    package var textures: [SkyTexture: EnvironmentImage] = [:]
    package var dimensions: [String: DimensionAtmosphere] = [:]
    package var biomes: [String: BiomeAtmosphere] = [:]
    package var day: [String: EnvironmentTrack] = [:]
    package var modernLightmap = false
    package var issues: [String] = []

    package init() {}

    package static func color(_ value: Any?) -> SIMD4<Float>? {
        if let value = value as? String, value.hasPrefix("#"), let hex = UInt32(value.dropFirst(), radix: 16), value.count == 7 || value.count == 9 {
            return SIMD4(Float(hex >> 16 & 255) / 255, Float(hex >> 8 & 255) / 255, Float(hex & 255) / 255, value.count == 9 ? Float(hex >> 24) / 255 : 1)
        }
        if let value = value as? Int {
            return SIMD4(Float(value >> 16 & 255) / 255, Float(value >> 8 & 255) / 255, Float(value & 255) / 255, 1)
        }
        return nil
    }

    private static func attributes(_ fields: [String: Any]) -> [String: SIMD4<Float>] {
        var result: [String: SIMD4<Float>] = [:]
        for (key, value) in fields where key.hasPrefix("minecraft:visual/") {
            let name = String(key.dropFirst("minecraft:visual/".count))
            if let number = value as? NSNumber { result[name] = SIMD4(repeating: number.floatValue) } else if let color = color(value) { result[name] = color }
        }
        return result
    }

    package static func load(_ archive: ZipArchive) throws -> Self {
        var result = Self()
        if let version = try archive.read("version.json"), let json = try JSONSerialization.jsonObject(with: version) as? [String: Any],
            let id = json["id"] as? String
        {
            result.modernLightmap = (Int(id.split(separator: ".").first ?? "") ?? 0) >= 26
        }
        func image(_ path: String) throws -> EnvironmentImage? {
            guard let bytes = try archive.read("assets/minecraft/textures/" + path + ".png", limit: 16 << 20) else { return nil }
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                image.width > 0, image.height > 0, image.width <= 2048, image.height <= 2048, image.width * image.height <= 1 << 20
            else {
                throw WorldError.invalid("Invalid environment texture: " + path)
            }
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let valid = pixels.withUnsafeMutableBytes { data -> Bool in
                guard
                    let context = CGContext(
                        data: data.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard valid else { throw WorldError.invalid("Cannot decode environment texture: " + path) }
            for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 0 && pixels[i + 3] < 255 {
                for channel in 0..<3 { pixels[i + channel] = UInt8(min(255, Int(pixels[i + channel]) * 255 / Int(pixels[i + 3]))) }
            }
            return EnvironmentImage(width: image.width, height: image.height, pixels: pixels)
        }
        let names: [SkyTexture: [String]] = [
            .sun: ["environment/celestial/sun", "environment/sun"], .clouds: ["environment/clouds"],
            .rain: ["environment/rain"], .snow: ["environment/snow"], .end: ["environment/end_sky"],
        ]
        for (kind, paths) in names {
            for path in paths {
                do {
                    if let value = try image(path) {
                        result.textures[kind] = value
                        break
                    }
                } catch { result.issues.append(error.localizedDescription) }
            }
            if result.textures[kind] == nil { result.issues.append("Environment texture is unavailable: " + paths[0]) }
        }
        let moons = ["full_moon", "waning_gibbous", "third_quarter", "waning_crescent", "new_moon", "waxing_crescent", "first_quarter", "waxing_gibbous"]
        let atlas = try image("environment/moon_phases")
        for (phase, name) in moons.enumerated() {
            let kind = SkyTexture(rawValue: phase + 1)!
            if let value = try image("environment/celestial/moon/" + name) {
                result.textures[kind] = value
            } else if let atlas, atlas.width % 4 == 0, atlas.height % 2 == 0 {
                let width = atlas.width / 4
                let height = atlas.height / 2
                let x = phase % 4 * width
                let y = phase / 4 * height
                var pixels = [UInt8]()
                pixels.reserveCapacity(width * height * 4)
                for row in y..<y + height { pixels += atlas.pixels[(row * atlas.width + x) * 4..<(row * atlas.width + x + width) * 4] }
                result.textures[kind] = EnvironmentImage(width: width, height: height, pixels: pixels)
            } else {
                result.issues.append("Moon texture is unavailable: " + name)
            }
        }
        for path in archive.entries.keys.sorted() where path.hasPrefix("data/") && path.hasSuffix(".json") {
            let parts = path.split(separator: "/")
            guard parts.count >= 4 else { continue }
            let isDimension = parts[2] == "dimension_type"
            let isBiome = parts.count >= 5 && parts[2] == "worldgen" && parts[3] == "biome"
            guard isDimension || isBiome || path == "data/minecraft/timeline/day.json" else { continue }
            guard let bytes = try archive.read(path, limit: 1 << 20), let fields = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                continue
            }
            if isDimension {
                let id = String(parts[1]) + ":" + parts.dropFirst(3).joined(separator: "/").dropLast(5)
                var style = DimensionAtmosphere.builtin(id)
                let sky = fields["skybox"] as? String ?? fields["effects"] as? String
                if let sky {
                    style.sky =
                        [
                            "overworld": .overworld, "none": .nether, "end": .end, "minecraft:overworld": .overworld, "minecraft:the_nether": .nether,
                            "minecraft:the_end": .end,
                        ][sky] ?? .unknown
                }
                style.hasSkylight = fields["has_skylight"] as? Bool ?? style.hasSkylight
                style.ambient = (fields["ambient_light"] as? NSNumber)?.floatValue ?? style.ambient
                style.attributes = attributes(fields["attributes"] as? [String: Any] ?? [:])
                style.cloudHeight = style.attributes["cloud_height"]?.x ?? (fields["cloud_height"] as? NSNumber)?.floatValue ?? style.cloudHeight
                result.dimensions[id] = style
            } else if isBiome {
                let id = String(parts[1]) + ":" + parts.dropFirst(4).joined(separator: "/").dropLast(5)
                var values = attributes(fields["attributes"] as? [String: Any] ?? [:])
                let effects = fields["effects"] as? [String: Any] ?? [:]
                for name in ["sky_color", "fog_color", "water_fog_color"] { if values[name] == nil { values[name] = color(effects[name]) } }
                result.biomes[id] = BiomeAtmosphere(
                    temperature: (fields["temperature"] as? NSNumber)?.floatValue ?? 0.8,
                    precipitation: fields["has_precipitation"] as? Bool ?? (fields["precipitation"] as? String).map { $0 != "none" } ?? false,
                    frozen: fields["temperature_modifier"] as? String == "frozen", attributes: values)
            } else {
                let period = (fields["period_ticks"] as? NSNumber)?.floatValue ?? 24000
                for (key, value) in fields["tracks"] as? [String: [String: Any]] ?? [:] where key.hasPrefix("minecraft:visual/") {
                    let name = String(key.dropFirst("minecraft:visual/".count))
                    let frames = (value["keyframes"] as? [[String: Any]] ?? []).compactMap { frame -> EnvironmentTrack.Keyframe? in
                        guard let tick = (frame["ticks"] as? NSNumber)?.floatValue else { return nil }
                        let color = color(frame["value"])
                        let number = (frame["value"] as? NSNumber)?.floatValue
                        guard let resolved = number.map({ SIMD4<Float>(repeating: $0) }) ?? color else { return nil }
                        return EnvironmentTrack.Keyframe(tick: tick, value: resolved)
                    }
                    let ease = (value["ease"] as? [String: Any])?["cubic_bezier"] as? [Float]
                    result.day[name] = EnvironmentTrack(
                        period: period, frames: frames, modifier: value["modifier"] as? String ?? "replace",
                        bezier: ease?.count == 4 ? SIMD4(ease![0], ease![1], ease![2], ease![3]) : nil)
                }
            }
        }
        return result
    }
}
