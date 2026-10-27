import AtlasCore
import CoreGraphics
import Foundation
import ImageIO
import WorldModel

enum AtlasImages {
    static func write(_ pixels: Data, width: Int, height: Int, to file: URL) throws {
        guard width > 0, height > 0, width <= 8192, height <= 8192, pixels.count == width * height * 4,
            let provider = CGDataProvider(data: pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent),
            let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)
        else {
            throw WorldError.invalid("Unable to create bounded atlas PNG")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw WorldError.invalid("Unable to write atlas PNG") }
    }

    static func overview(catalog: AtlasCatalog, result: AtlasBuildResult, store: AtlasTileStore, output: URL) throws -> [String] {
        guard let first = result.tiles.first else { return [] }
        let step = first.key.step
        let lowX = floorDiv(catalog.bounds[0], step)
        let lowZ = floorDiv(catalog.bounds[1], step)
        let width = floorDiv(catalog.bounds[2], step) - lowX + 1
        let height = floorDiv(catalog.bounds[3], step) - lowZ + 1
        guard width <= 8192, height <= 8192, width * height <= 16_777_216 else {
            throw WorldError.invalid("Overview PNG exceeds the prototype image budget; use a coarser level")
        }
        var rgba = Data(count: width * height * 4)
        var mask = Data(count: width * height * 4)
        for record in result.tiles {
            try Task.checkCancellation()
            guard let tile = try store.read(record.key) else { throw WorldError.invalid("Completed atlas tile is missing") }
            let side = tile.key.side
            let ox = tile.key.x * side - lowX
            let oz = tile.key.z * side - lowZ
            for z in max(0, -oz)..<min(side, height - oz) {
                for x in max(0, -ox)..<min(side, width - ox) {
                    let source = x + z * side
                    let target = x + ox + (z + oz) * width
                    for c in 0..<3 {
                        rgba[target * 4 + c] = tile.rgba[source * 4 + c]
                        mask[target * 4 + c] = tile.known[source]
                    }
                    rgba[target * 4 + 3] = UInt8(Int(tile.rgba[source * 4 + 3]) * Int(tile.known[source]) / 255)
                    mask[target * 4 + 3] = 255
                }
            }
        }
        let map = output.appendingPathComponent("overview.png")
        let known = output.appendingPathComponent("coverage.png")
        try write(rgba, width: width, height: height, to: map)
        try write(mask, width: width, height: height, to: known)
        return [map.path, known.path]
    }
}
