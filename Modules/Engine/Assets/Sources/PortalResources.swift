import CoreGraphics
import Formats
import Foundation
import ImageIO
import RenderStyle
import WorldModel

package struct PortalResources: Sendable {
    package static let textureName = "structura/end_portal"
    package static let gatewayTextureName = "structura/end_gateway"
    private static let skyTextureName = "environment/end_sky"
    private static let surfaceTextureNames = ["entity/end_portal/end_portal", "entity/end_portal"]
    package let sky: EnvironmentImage
    package let surface: EnvironmentImage
    package let surfaceTextureName: String
    package var originalTextureNames: Set<String> { ["minecraft:" + Self.skyTextureName, "minecraft:" + surfaceTextureName] }

    package static func load(_ archive: ZipArchive) throws -> Self? {
        func image(_ name: String) throws -> EnvironmentImage? {
            guard let bytes = try archive.read("assets/minecraft/textures/" + name + ".png", limit: 16 << 20) else { return nil }
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                image.width > 0, image.height > 0, image.width <= 2048, image.height <= 2048,
                let pixels = TexturePixel.rgba(image)
            else { throw WorldError.invalid("Invalid portal texture: " + name) }
            return EnvironmentImage(width: image.width, height: image.height, pixels: Array(pixels))
        }
        let surfaceName = Self.surfaceTextureNames.first { archive.entries["assets/minecraft/textures/" + $0 + ".png"] != nil } ?? Self.surfaceTextureNames[1]
        let sky = try image(Self.skyTextureName)
        let surface = try image(surfaceName)
        guard sky != nil || surface != nil else { return nil }
        guard let sky, let surface else { throw WorldError.invalid("End Portal needs both end_sky and end_portal textures") }
        return Self(sky: sky, surface: surface, surfaceTextureName: surfaceName)
    }

    package static func textureName(for identifier: String) -> String {
        identifier == "minecraft:end_gateway" ? gatewayTextureName : textureName
    }

    package func color(at uv: SIMD2<Float>, time: Float = 0, layers: UInt32 = RenderPortalLayers) -> SIMD3<Float> {
        func sample(_ image: EnvironmentImage, _ uv: SIMD2<Float>) -> SIMD3<Float> {
            let x = min(image.width - 1, Int(floor((uv.x - floor(uv.x)) * Float(image.width))))
            let y = min(image.height - 1, Int(floor((uv.y - floor(uv.y)) * Float(image.height))))
            let offset = (x + y * image.width) * 4
            func linear(_ channel: Int) -> Float {
                let value = Float(image.pixels[offset + channel]) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return SIMD3(linear(0), linear(1), linear(2))
        }
        func tint(_ layer: UInt32) -> SIMD3<Float> {
            let color = RenderPortalColor(layer)
            return SIMD3(color.x, color.y, color.z)
        }
        var color = sample(sky, uv) * tint(0)
        for layer in 0..<layers {
            let coordinates = RenderPortalCoordinates(uv.x, uv.y, layer + 1, time)
            color += sample(surface, coordinates) * tint(layer)
        }
        return color
    }

    package var textures: [TexturePixels] {
        [texture(name: Self.textureName, layers: RenderPortalLayers), texture(name: Self.gatewayTextureName, layers: RenderGatewayLayers)]
    }

    private func texture(name: String, layers: UInt32) -> TexturePixels {
        var pixels = [UInt8](repeating: 255, count: TexturePixels.byteCount)
        for y in 0..<TexturePixels.side {
            for x in 0..<TexturePixels.side {
                let color = color(at: SIMD2((Float(x) + 0.5) / Float(TexturePixels.side), (Float(y) + 0.5) / Float(TexturePixels.side)), layers: layers)
                for channel in 0..<3 {
                    let linear = max(0, color[channel])
                    let value = linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
                    pixels[(x + y * TexturePixels.side) * 4 + channel] = UInt8(clamping: Int((value * 255).rounded()))
                }
            }
        }
        return TexturePixels(name: name, rgba: pixels)
    }
}
