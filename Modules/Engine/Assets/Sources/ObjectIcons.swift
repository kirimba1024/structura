import Formats
import Concurrency
import WorldModel
import Foundation
import CoreGraphics
import ImageIO

package struct ObjectIcon: Equatable, Sendable {
    package let width: Int
    package let height: Int
    package let pixels: [UInt8]
    package let outlined: Bool
    package init(width: Int, height: Int, pixels: [UInt8], outlined: Bool) {
        self.width = width
        self.height = height
        self.pixels = pixels
        self.outlined = outlined
    }
}

package enum ObjectIcons {
    package struct LoadResult: Sendable {
        package var icons: [String:ObjectIcon] = [:]
        package var issues: [String] = []
        package init(icons: [String:ObjectIcon] = [:], issues: [String] = []) {
            self.icons = icons
            self.issues = issues
        }
    }

    private static let prefix = "assets/journeymap/icon/entity/"

    package static func load(_ archive: ZipArchive,progress: @Sendable (LoadingStep) throws -> Void = { _ in }) throws -> LoadResult {
        var paths: [String:String] = [:]
        for path in archive.entries.keys.sorted() {
            guard let identifier = identifier(path) else { continue }
            if paths[identifier] == nil || path.hasSuffix("_outline.png") { paths[identifier] = path }
        }
        var result = LoadResult(),bytes = 0
        let identifiers = paths.keys.sorted().prefix(512)
        if paths.count > identifiers.count {
            result.issues.append("Skipped \(paths.count-identifiers.count) entity icons beyond the 512-icon limit")
        }
        for (index,identifier) in identifiers.enumerated() {
            try progress(LoadingStep(title: "Entity icons",completed: index,total: identifiers.count))
            let path = paths[identifier]!
            do {
                guard let entry = archive.entries[path],entry.expanded <= 256 << 10,entry.compressed <= 256 << 10,
                      let data = try archive.read(path,limit: 256 << 10) else {
                    throw WorldError.invalid("Entity icon exceeds 256 KiB")
                }
                let icon = try decode(data,outlined: path.hasSuffix("_outline.png"))
                guard bytes+icon.pixels.count <= 8 << 20 else { throw WorldError.invalid("Entity icons exceed 8 MiB") }
                bytes += icon.pixels.count
                result.icons[identifier] = icon
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.issues.append("Skipped entity icon \(path): \(error.localizedDescription)")
            }
        }
        return result
    }

    private static func identifier(_ path: String) -> String? {
        guard path.hasPrefix(prefix),path.hasSuffix(".png") else { return nil }
        var parts = path.dropFirst(prefix.count).dropLast(4).split(separator: "/",omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2,parts.allSatisfy({ value in
            !value.isEmpty && value != "." && value != ".." && value.utf8.allSatisfy { byte in
                (97...122).contains(byte) || (48...57).contains(byte) || [45,46,95].contains(byte)
            }
        }) else { return nil }
        if parts[parts.count-1].hasSuffix("_outline") { parts[parts.count-1].removeLast(8) }
        guard !parts[parts.count-1].isEmpty else { return nil }
        return parts[0]+":"+parts.dropFirst().joined(separator: "/")
    }

    private static func decode(_ data: Data,outlined: Bool) throws -> ObjectIcon {
        guard data.starts(with: [137,80,78,71,13,10,26,10]),
              let source = CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...128).contains(width),(1...128).contains(height),
              let image = CGImageSourceCreateImageAtIndex(source,0,nil) else {
            throw WorldError.invalid("Entity icons must be static PNG images up to 128 by 128 pixels")
        }
        var pixels = [UInt8](repeating: 0,count: width*height*4)
        let decoded = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress,width: width,height: height,bitsPerComponent: 8,bytesPerRow: width*4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image,in: CGRect(x: 0,y: 0,width: width,height: height))
            return true
        }
        guard decoded,stride(from: 3,to: pixels.count,by: 4).contains(where: { pixels[$0] > 25 }) else {
            throw WorldError.invalid("Entity icon is empty")
        }
        for offset in stride(from: 0,to: pixels.count,by: 4) where pixels[offset+3] > 0 && pixels[offset+3] < 255 {
            for channel in 0..<3 { pixels[offset+channel] = UInt8(min(255,Int(pixels[offset+channel])*255/Int(pixels[offset+3]))) }
        }
        return ObjectIcon(width: width,height: height,pixels: pixels,outlined: outlined)
    }
}
