import CoreGraphics
import Foundation
import ImageIO
import WorldModel

package struct TextureAnimation: Codable, Sendable {
    package let base: Int
    package let frames: [Int]
    package let durations: [Int]
    package let interpolate: Bool

    package func sample(at seconds: Double) -> SIMD4<UInt32> {
        let total = durations.reduce(0, +)
        let ticks = max(0, seconds) * 20
        var current = ticks.truncatingRemainder(dividingBy: Double(total))
        for i in frames.indices {
            if current < Double(durations[i]) {
                let blend = interpolate ? Float(current / Double(durations[i])) : 0
                return SIMD4(UInt32(frames[i]), UInt32(frames[(i + 1) % frames.count]), blend.bitPattern, 0)
            }
            current -= Double(durations[i])
        }
        return SIMD4(UInt32(frames[0]), UInt32(frames[0]), 0, 0)
    }
    package init(base: Int, frames: [Int], durations: [Int], interpolate: Bool) {
        self.base = base
        self.frames = frames
        self.durations = durations
        self.interpolate = interpolate
    }
}

package enum BlockTextureLoader {
    package static func load(
        _ data: Data, metadata: Data?, name: String, base: Int, check: () throws -> Void = {}
    ) throws -> (textures: [TexturePixels], animation: TextureAnimation?) {
        try check()
        guard let image = PixelImage.png(data, maximumWidth: 4096, maximumHeight: 65536, byteBudget: 64 << 20)
        else { throw WorldError.invalid("Invalid block texture: \(name)") }
        let root: [String: Any]?
        if let metadata {
            guard let fields = try JSONSerialization.jsonObject(with: metadata) as? [String: Any] else { throw WorldError.invalid("Invalid texture metadata") }
            root = fields
        } else {
            root = nil
        }
        let animation = root?["animation"] as? [String: Any]
        let frameWidth = (animation?["width"] as? Int) ?? image.width
        let frameHeight = (animation?["height"] as? Int) ?? frameWidth
        guard frameWidth > 0, frameWidth == frameHeight, image.width % frameWidth == 0, image.height % frameHeight == 0 else {
            throw WorldError.invalid("Block animation requires square frames: \(name)")
        }
        let count = image.width / frameWidth * (image.height / frameHeight)
        guard count <= 1024 else { throw WorldError.invalid("Too many animation frames: \(name)") }
        let frameTime = animation?["frametime"] as? Int ?? 1
        guard (1...1_000_000).contains(frameTime) else { throw WorldError.invalid("Invalid animation frame time") }
        var frames: [Int] = []
        var durations: [Int] = []
        if let configured = animation?["frames"] as? [Any], !configured.isEmpty {
            for frame in configured {
                let fields = frame as? [String: Any]
                let index = frame as? Int ?? fields?["index"] as? Int
                let time = fields?["time"] as? Int ?? frameTime
                guard let index, (0..<count).contains(index), (1...1_000_000).contains(time) else {
                    throw WorldError.invalid("Invalid animation sequence: \(name)")
                }
                frames.append(index)
                durations.append(time)
            }
        } else {
            frames = animation == nil ? [0] : Array(0..<count)
            durations = Array(repeating: frameTime, count: frames.count)
        }
        guard frames.count <= 4096 else { throw WorldError.invalid("Animation sequence is too long") }
        let unique = [frames[0]] + Set(frames.dropFirst()).subtracting([frames[0]]).sorted()
        let mapped = Dictionary(uniqueKeysWithValues: unique.enumerated().map { ($1, base + $0) })
        let textures = try unique.map { index -> TexturePixels in
            try check()
            let columns = image.width / frameWidth
            guard
                let tile = image.cropping(to: CGRect(x: index % columns * frameWidth, y: index / columns * frameHeight, width: frameWidth, height: frameHeight))
            else { throw WorldError.invalid("Invalid animation frame") }
            var rgba = [UInt8](repeating: 0, count: TexturePixels.byteCount)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard
                    let context = CGContext(
                        data: bytes.baseAddress, width: TexturePixels.side, height: TexturePixels.side, bitsPerComponent: 8,
                        bytesPerRow: TexturePixels.rowBytes,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.interpolationQuality = .none
                context.draw(tile, in: CGRect(x: 0, y: 0, width: TexturePixels.side, height: TexturePixels.side))
                return true
            }
            guard ok else { throw WorldError.invalid("Unable to decode block pixels") }
            for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] > 0 && rgba[i + 3] < 255 {
                for c in 0..<3 { rgba[i + c] = UInt8(min(255, Int(rgba[i + c]) * 255 / Int(rgba[i + 3]))) }
            }
            return TexturePixels(name: index == frames[0] ? name : name + "@\(index)", rgba: rgba)
        }
        let sequence = TextureAnimation(
            base: base, frames: frames.map { mapped[$0]! }, durations: durations, interpolate: animation?["interpolate"] as? Bool ?? false)
        return (textures, frames.count > 1 ? sequence : nil)
    }
}
