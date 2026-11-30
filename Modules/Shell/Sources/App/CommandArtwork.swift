import AppKit
import Assets
import Concurrency
import Formats
import Foundation
import Observation
import PixelUI
import SwiftUI
import WorldModel

@Observable @MainActor final class CommandArtworkStore {
    struct Key: Hashable {
        let client: URL?
    }
    private(set) var images = ActionIconImages()
    @ObservationIgnored private var ready: Key?
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var cached: Cached?
    struct Cached: Sendable {
        let stamp: ResourceStamp?
        let artwork: ClientArtwork
    }

    func prepare(client: URL?, report: @escaping (String) -> Void) async {
        let key = Key(client: client)
        let generation = UUID()
        request = generation
        guard ready != key else { return }
        let cached = self.cached
        let ink = NSColor(Appearance.ink).usingColorSpace(.sRGB) ?? .black
        let tint = SIMD3<UInt8>(
            UInt8((ink.redComponent * 255).rounded()), UInt8((ink.greenComponent * 255).rounded()), UInt8((ink.blueComponent * 255).rounded()))
        do {
            let result = try await WorkPool.inventory.runCancellable { check in
                try Self.load(client: client, cached: cached, tint: tint, check: check)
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

    nonisolated static func load(client: URL?, cached: Cached? = nil, tint: SIMD3<UInt8>, check: @Sendable () throws -> Void = {}) throws -> Result {
        let requested = PixelActionSymbols.sources
        let textures = Set(requested.compactMap { source -> String? in if case .texture(let name) = source { name } else { nil } })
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
        var sources: [PixelActionSymbol.Source: ObjectIcon] = [:]
        for source in requested {
            try check()
            switch source {
            case .texture(let name): sources[source] = artwork.textures[name]
            case .glyph(let text): sources[source] = artwork.glyphs[text]
            case .bundled(let name):
                guard let url = PixelActionSymbols.bundledURL(name) else {
                    issues.append("Missing bundled status artwork: " + name)
                    continue
                }
                do { sources[source] = try ClientArtwork.png(Data(contentsOf: url), maximumWidth: 16, maximumHeight: 16, byteBudget: 1024) } catch {
                    issues.append(name + ": " + error.localizedDescription)
                }
            }
        }
        var images = ActionIconImages()
        for name in PixelActionSymbols.canonicalNames.sorted() {
            try check()
            guard let symbol = PixelActionSymbols.definition(name), let base = sources[symbol.source] else {
                if client != nil && !nativeFailed { issues.append("Missing image for status " + name) }
                continue
            }
            let icon: ObjectIcon
            if case .glyph = symbol.source {
                icon = ClientArtwork.resized(base, side: 16, tint: tint)
            } else if base.width == 16, base.height == 16 {
                icon = base
            } else {
                icon = ClientArtwork.resized(base, side: 16)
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
            guard try ResourceStamp(client) == stamp else { throw WorldError.invalid("Minecraft client changed while preparing status artwork") }
        }
        return Result(images: images, artwork: artwork, stamp: stamp, issues: issues.sorted())
    }
}

struct MinecraftActionArtwork: ViewModifier {
    let application: AppSession
    func body(content: Content) -> some View {
        content.environment(\.actionIconImages, application.commandArtwork.images)
            .task(id: CommandArtworkStore.Key(client: application.client)) {
                await application.commandArtwork.prepare(client: application.client) { application.issues.report($0) }
            }
    }
}
