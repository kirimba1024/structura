import CoreGraphics
import Formats
import Foundation
import Minecraft
import WorldModel

package struct ClientArtwork: Sendable {
    package var textures: [String: ObjectIcon] = [:]
    package var glyphs: [String: ObjectIcon] = [:]
    package var issues: [String] = []
    package static let byteLimit = 4 << 20
    package init() {}

    package static func load(_ archive: ZipArchive, textures: Set<String>, glyphs: Set<String>, check: @Sendable () throws -> Void = {}) throws -> Self {
        guard textures.count <= 192, glyphs.count <= 64, glyphs.allSatisfy({ (1...4).contains($0.unicodeScalars.count) }) else {
            throw WorldError.invalid("Too many interface artwork resources")
        }
        var result = Self()
        var decoded: [String: ObjectIcon] = [:]
        var bytes = 0
        func image(_ name: String, font: Bool = false) throws -> ObjectIcon? {
            if let ready = decoded[name] { return ready }
            let resource = ResourceIdentifier(name)
            guard !resource.path.isEmpty, !resource.path.hasPrefix("/"), !resource.path.split(separator: "/").contains("..") else {
                throw WorldError.invalid("Invalid interface texture: " + name)
            }
            try check()
            let path = "assets/\(resource.namespace)/textures/\(resource.path).png"
            guard let data = try archive.read(path, limit: 256 << 10) else { return nil }
            let icon: ObjectIcon
            do { icon = try png(data, maximumWidth: font ? 1024 : 256, maximumHeight: font ? 2048 : 256, byteBudget: byteLimit - bytes) } catch {
                throw WorldError.invalid("Invalid interface PNG: " + path)
            }
            bytes += icon.pixels.count
            decoded[name] = icon
            return icon
        }
        for name in textures.sorted() {
            do { if let icon = try image(name) { result.textures[name] = icon } } catch is CancellationError { throw CancellationError() } catch {
                result.issues.append(error.localizedDescription)
            }
        }
        let codes = Set(glyphs.flatMap { $0.unicodeScalars.map(\.value) })
        var cells: [UInt32: ObjectIcon] = [:]
        var visited = Set<String>()
        func font(_ name: String) throws {
            try check()
            guard visited.insert(name).inserted, visited.count <= 32 else { return }
            let resource = ResourceIdentifier(name)
            guard !resource.path.isEmpty, !resource.path.hasPrefix("/"), !resource.path.split(separator: "/").contains("..") else {
                throw WorldError.invalid("Invalid interface font: " + name)
            }
            guard let data = try archive.read("assets/\(resource.namespace)/font/\(resource.path).json", limit: 256 << 10),
                let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let providers = root["providers"] as? [[String: Any]]
            else { return }
            for provider in providers {
                if provider["type"] as? String == "reference", let child = provider["id"] as? String {
                    try font(child)
                    continue
                }
                guard provider["type"] as? String == "bitmap", let file = provider["file"] as? String,
                    let rows = provider["chars"] as? [String], let columns = rows.first?.unicodeScalars.count,
                    columns > 0, rows.count <= 512, rows.allSatisfy({ $0.unicodeScalars.count == columns }),
                    rows.contains(where: { row in row.unicodeScalars.contains { codes.contains($0.value) && cells[$0.value] == nil } }),
                    let sheet = try image(String(file.dropLast(file.hasSuffix(".png") ? 4 : 0)), font: true),
                    sheet.width % columns == 0, sheet.height % rows.count == 0
                else { continue }
                let width = sheet.width / columns
                let height = sheet.height / rows.count
                guard (1...128).contains(width), (1...128).contains(height) else { throw WorldError.invalid("Invalid interface font cells") }
                for (y, row) in rows.enumerated() {
                    for (x, scalar) in row.unicodeScalars.enumerated() where codes.contains(scalar.value) && cells[scalar.value] == nil {
                        var pixels = [UInt8](repeating: 0, count: width * height * 4)
                        for dy in 0..<height {
                            let start = ((y * height + dy) * sheet.width + x * width) * 4
                            pixels.replaceSubrange(dy * width * 4..<(dy + 1) * width * 4, with: sheet.pixels[start..<start + width * 4])
                        }
                        cells[scalar.value] = ObjectIcon(width: width, height: height, pixels: pixels, outlined: false)
                    }
                }
            }
        }
        if !glyphs.isEmpty { try font("minecraft:default") }
        for text in glyphs.sorted() {
            try check()
            let characters = text.unicodeScalars.compactMap { cells[$0.value] }.compactMap(trim)
            guard characters.count == text.unicodeScalars.count else {
                result.issues.append("Missing Minecraft interface glyph: " + text)
                continue
            }
            let width = characters.reduce(0) { $0 + $1.width } + characters.count - 1
            let height = characters.map(\.height).max()!
            guard width * height <= (byteLimit - bytes) / 4 else { throw WorldError.invalid("Interface glyphs exceed the 4 MiB image limit") }
            bytes += width * height * 4
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            var left = 0
            for character in characters {
                for y in 0..<character.height {
                    for x in 0..<character.width {
                        let source = (x + y * character.width) * 4
                        let target = (left + x + (y + (height - character.height) / 2) * width) * 4
                        pixels.replaceSubrange(target..<target + 4, with: character.pixels[source..<source + 4])
                    }
                }
                left += character.width + 1
            }
            result.glyphs[text] = ObjectIcon(width: width, height: height, pixels: pixels, outlined: false)
        }
        return result
    }

    package static func png(_ data: Data, maximumWidth: Int = 256, maximumHeight: Int = 256, byteBudget: Int = byteLimit) throws -> ObjectIcon {
        guard data.count <= 256 << 10,
            let image = PixelImage.png(data, maximumWidth: maximumWidth, maximumHeight: maximumHeight, byteBudget: byteBudget),
            let pixels = TexturePixel.rgba(image)
        else { throw WorldError.invalid("Interface artwork must be a bounded static PNG") }
        return ObjectIcon(width: image.width, height: image.height, pixels: Array(pixels), outlined: false)
    }

    package static func trim(_ icon: ObjectIcon) -> ObjectIcon? {
        guard (1...4096).contains(icon.width), (1...4096).contains(icon.height), icon.pixels.count == icon.width * icon.height * 4 else { return nil }
        var loX = icon.width
        var loY = icon.height
        var hiX = -1
        var hiY = -1
        for y in 0..<icon.height {
            for x in 0..<icon.width where icon.pixels[(x + y * icon.width) * 4 + 3] > 0 {
                loX = min(loX, x)
                loY = min(loY, y)
                hiX = max(hiX, x)
                hiY = max(hiY, y)
            }
        }
        guard hiX >= loX, hiY >= loY else { return nil }
        let width = hiX - loX + 1
        let height = hiY - loY + 1
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let start = (loX + (loY + y) * icon.width) * 4
            pixels.replaceSubrange(y * width * 4..<(y + 1) * width * 4, with: icon.pixels[start..<start + width * 4])
        }
        return ObjectIcon(width: width, height: height, pixels: pixels, outlined: icon.outlined)
    }

    package struct Layer: Sendable {
        package let icon: ObjectIcon
        package let x: Int
        package let y: Int
        package let side: Int
        package var tint: SIMD3<UInt8>?
        package var turn: Int
        package init(_ icon: ObjectIcon, x: Int = 0, y: Int = 0, side: Int, tint: SIMD3<UInt8>? = nil, turn: Int = 0) {
            self.icon = icon
            self.x = x
            self.y = y
            self.side = side
            self.tint = tint
            self.turn = turn
        }
    }

    package static func compose(_ layers: [Layer], side: Int) -> ObjectIcon {
        precondition((1...64).contains(side) && layers.count <= 16)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for layer in layers {
            guard let icon = trim(layer.icon), layer.side > 0, layer.side <= 64 else { continue }
            let scale = Double(layer.side) / Double(max(icon.width, icon.height))
            let width = max(1, Int((Double(icon.width) * scale).rounded()))
            let height = max(1, Int((Double(icon.height) * scale).rounded()))
            let left = layer.x + (layer.side - width) / 2
            let top = layer.y + (layer.side - height) / 2
            let turn = (layer.turn % 4 + 4) % 4
            for y in 0..<height {
                for x in 0..<width {
                    let point: (Int, Int)
                    switch turn {
                    case 1: point = (layer.side - 1 - (top + y - layer.y), left + x - layer.x)
                    case 2: point = (layer.side - 1 - (left + x - layer.x), layer.side - 1 - (top + y - layer.y))
                    case 3: point = (top + y - layer.y, layer.side - 1 - (left + x - layer.x))
                    default: point = (left + x - layer.x, top + y - layer.y)
                    }
                    let dx = layer.x + point.0
                    let dy = layer.y + point.1
                    guard (0..<side).contains(dx), (0..<side).contains(dy) else { continue }
                    let source = ((x * icon.width / width) + (y * icon.height / height) * icon.width) * 4
                    let target = (dx + dy * side) * 4
                    let alpha = Int(icon.pixels[source + 3])
                    let old = Int(pixels[target + 3])
                    let total = alpha * 255 + old * (255 - alpha)
                    for channel in 0..<3 {
                        let value = Int(layer.tint?[channel] ?? icon.pixels[source + channel])
                        pixels[target + channel] =
                            total == 0 ? 0 : UInt8(clamping: (value * alpha * 255 + Int(pixels[target + channel]) * old * (255 - alpha) + total / 2) / total)
                    }
                    pixels[target + 3] = UInt8(clamping: (total + 127) / 255)
                }
            }
        }
        return ObjectIcon(width: side, height: side, pixels: pixels, outlined: false)
    }
}
