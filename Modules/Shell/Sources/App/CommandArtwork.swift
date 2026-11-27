import Analysis
import AppKit
import Assets
import Concurrency
import DataUI
import Formats
import Foundation
import Observation
import PixelUI
import SwiftUI
import WorldModel

@Observable @MainActor final class CommandArtworkStore {
    struct Key: Hashable {
        let client: URL?
        let materials: UUID?
    }
    private(set) var images = ActionIconImages()
    @ObservationIgnored private var ready: Key?
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var cached: Cached?
    struct Cached: Sendable {
        let stamp: ResourceStamp?
        let artwork: ClientArtwork
    }

    func prepare(client: URL?, materials: MaterialLibrary?, report: @escaping (String) -> Void) async {
        let key = Key(client: client, materials: materials?.identity)
        let generation = UUID()
        request = generation
        guard ready != key else { return }
        let cached = self.cached
        let ink = NSColor(Appearance.ink).usingColorSpace(.sRGB) ?? .black
        let tint = SIMD3<UInt8>(
            UInt8((ink.redComponent * 255).rounded()), UInt8((ink.greenComponent * 255).rounded()), UInt8((ink.blueComponent * 255).rounded()))
        do {
            let result = try await WorkPool.inventory.runCancellable { check in
                try Self.load(client: client, materials: materials, cached: cached, tint: tint, check: check)
            }
            try Task.checkCancellation()
            guard request == generation else { return }
            self.cached = Cached(stamp: result.stamp, artwork: result.artwork)
            images = result.images
            ready = key
            for issue in result.issues { report("Button artwork: " + issue) }
        } catch is CancellationError {
        } catch {
            guard request == generation else { return }
            images = ActionIconImages()
            ready = key
            report("Button artwork: " + error.localizedDescription)
        }
    }

    struct Result: Sendable {
        let images: ActionIconImages
        let artwork: ClientArtwork
        let stamp: ResourceStamp?
        let issues: [String]
    }

    nonisolated static func load(client: URL?, materials: MaterialLibrary?, cached: Cached? = nil, tint: SIMD3<UInt8>, check: @Sendable () throws -> Void = {})
        throws -> Result
    {
        let requested = PixelActionSymbols.sources
        let textures = Set(
            requested.compactMap { source -> String? in
                switch source {
                case .texture(let name): name
                case .item(_, let fallback): fallback
                case .glyph, .bundled, .system: nil
                }
            })
        let glyphs = Set(requested.compactMap { source -> String? in if case .glyph(let text) = source { text } else { nil } })
        var artwork = ClientArtwork()
        var stamp: ResourceStamp?
        var issues: [String] = []
        var nativeFailed = false
        if let client {
            do {
                stamp = try ResourceStamp(client)
                if let cached, cached.stamp == stamp {
                    artwork = cached.artwork
                } else {
                    artwork = try ClientArtwork.load(ZipArchive(url: client), textures: textures, glyphs: glyphs, check: check)
                }
                issues += artwork.issues
            } catch is CancellationError { throw CancellationError() } catch {
                nativeFailed = true
                issues.append(error.localizedDescription)
            }
        }
        let activeMaterials: MaterialLibrary?
        if let client, materials?.sourceArchives.first?.standardizedFileURL == client.standardizedFileURL {
            activeMaterials = materials
        } else {
            activeMaterials = nil
        }
        var sources: [PixelActionSymbol.Source: ObjectIcon] = [:]
        for source in requested {
            try check()
            switch source {
            case .system: continue
            case .texture(let name): sources[source] = artwork.textures[name]
            case .glyph(let text): sources[source] = artwork.glyphs[text]
            case .bundled(let name):
                guard let url = PixelActionSymbols.bundledURL(name) else {
                    issues.append("Missing bundled command artwork: " + name)
                    continue
                }
                do { sources[source] = try ClientArtwork.png(Data(contentsOf: url), maximumWidth: 16, maximumHeight: 16, byteBudget: 1024) } catch {
                    issues.append(name + ": " + error.localizedDescription)
                }
            case .item(let id, let fallback):
                sources[source] = artwork.textures[fallback]
                do {
                    if let materials = activeMaterials, let raster = try ResourcePreview.image(id, materials: materials) {
                        sources[source] = ObjectIcon(width: raster.width, height: raster.height, pixels: raster.pixels, outlined: false)
                    }
                } catch is CancellationError { throw CancellationError() } catch {
                    issues.append("Using the client texture for " + id + ": " + error.localizedDescription)
                }
            }
        }
        var images = ActionIconImages()
        for name in PixelActionSymbols.canonicalNames.sorted() {
            try check()
            guard let symbol = PixelActionSymbols.definition(name), symbol.source != .system else { continue }
            guard (sources[symbol.source] ?? symbol.fallback.flatMap { sources[$0] }) != nil, symbol.badge.map({ sources[$0] != nil }) ?? true else {
                if client != nil && !nativeFailed { issues.append("Missing image for command " + name) }
                continue
            }
            let source = sources[symbol.source] != nil ? symbol.source : symbol.fallback ?? symbol.source
            let base = sources[source]!
            let icon: ObjectIcon
            if case .glyph = source {
                icon = compose(symbol, sources: sources, side: 16, tint: tint)
            } else if base.width == 16, base.height == 16, symbol.badge == nil, symbol.copies == 1, symbol.grid == 1, symbol.turn == 0 {
                icon = base
            } else {
                icon = compose(symbol, sources: sources, side: 16, tint: tint)
            }
            var pixels = icon.pixels
            for index in stride(from: 0, to: pixels.count, by: 4) {
                pixels[index + 3] = UInt8((Int(pixels[index + 3]) * 3 + 127) / 255 * 85)
                if pixels[index + 3] == 0 { for channel in 0..<3 { pixels[index + channel] = 0 } }
            }
            guard let image = PixelImage.rgba(Data(pixels), width: 16, height: 16) else { continue }
            images.compact[name] = image
            images.regular[name] = image
            images.large[name] = image
        }
        for (alias, name) in PixelActionSymbols.aliases {
            images.compact[alias] = images.compact[name]
            images.regular[alias] = images.regular[name]
            images.large[alias] = images.large[name]
        }
        try check()
        if let client, let stamp {
            guard try ResourceStamp(client) == stamp else { throw WorldError.invalid("Minecraft client changed while preparing button artwork") }
        }
        return Result(images: images, artwork: artwork, stamp: stamp, issues: issues.sorted())
    }

    nonisolated static func compose(_ symbol: PixelActionSymbol, sources: [PixelActionSymbol.Source: ObjectIcon], side: Int, tint: SIMD3<UInt8>) -> ObjectIcon {
        var layers: [ClientArtwork.Layer] = []
        func color(_ source: PixelActionSymbol.Source) -> SIMD3<UInt8>? {
            if case .glyph(let text) = source { return ["☀", "⚡", "⭐"].contains(text) ? SIMD3(255, 170, 0) : tint }
            return nil
        }
        let source = sources[symbol.source] != nil ? symbol.source : symbol.fallback ?? symbol.source
        if let base = sources[source] {
            if symbol.grid > 1 {
                let cell = (side - (symbol.grid - 1)) / symbol.grid
                for y in 0..<symbol.grid {
                    for x in 0..<symbol.grid {
                        layers.append(.init(base, x: x * (cell + 1), y: y * (cell + 1), side: cell, tint: color(source)))
                    }
                }
            } else if case .glyph(let text) = source, ["☀", "⚡", "⭐"].contains(text) {
                layers.append(.init(base, x: 1, y: 1, side: side - 1, tint: tint, turn: symbol.turn))
                layers.append(.init(base, side: side - 1, tint: color(source), turn: symbol.turn))
            } else {
                let step = side >= 20 ? 3 : 2
                let extent = side - step * (symbol.copies - 1)
                for copy in 0..<symbol.copies {
                    layers.append(.init(base, x: copy * step, y: copy * step, side: extent, tint: color(source), turn: symbol.turn))
                }
            }
        }
        if let source = symbol.badge, let icon = sources[source] {
            let extent = side / 2
            let position = side - extent - 1
            if case .glyph = source {
                layers.append(.init(icon, x: position + 1, y: position + 1, side: extent, tint: tint))
                layers.append(.init(icon, x: position, y: position, side: extent, tint: SIMD3(repeating: 255)))
            } else {
                layers.append(.init(icon, x: position, y: position, side: extent))
            }
        }
        return ClientArtwork.compose(layers, side: side)
    }
}

struct MinecraftActionArtwork: ViewModifier {
    let application: AppSession
    let materials: MaterialLibrary?
    func body(content: Content) -> some View {
        content.environment(\.actionIconImages, application.commandArtwork.images)
            .task(id: CommandArtworkStore.Key(client: application.client, materials: materials?.identity)) {
                await application.commandArtwork.prepare(client: application.client, materials: materials) { application.issues.report($0) }
            }
    }
}
