import Foundation

package struct PixelActionSymbol: Hashable, Sendable {
    package enum Source: Hashable, Sendable {
        case texture(String)
        case glyph(String)
        case bundled(String)
    }
    package let source: Source
    package init(_ source: Source) { self.source = source }
}

package enum PixelActionSymbols {
    package static var names: Set<String> { canonicalNames.union(aliases.keys) }
    package static var canonicalNames: Set<String> { Set(artwork.keys) }
    package static var sources: Set<PixelActionSymbol.Source> { Set(artwork.values.map(\.source)) }
    package static func definition(_ name: String) -> PixelActionSymbol? { artwork[aliases[name] ?? name] }
    package static func systemSymbol(_ name: String) -> String {
        if let command = CommandIcon(symbol: name) { return command.systemSymbol }
        if let value = systemSymbols[name] { return value }
        let key = aliases[name] ?? name
        if let value = systemSymbols[key] { return value }
        return key
    }
    private static let systemSymbols = [
        "structura.save": "square.and.arrow.down", "structura.items": "diamond.fill",
        "structura.blockdata": "curlybraces.square", "structura.names": "tag",
        "structura.pack": "shippingbox", "tree": "point.3.connected.trianglepath.dotted",
        "move.3d": "arrow.up.and.down.and.arrow.left.and.right",
        "camera.viewfinder": "viewfinder",
        "arrow.clockwise": "arrow.clockwise", "arrow.counterclockwise": "arrow.counterclockwise",
    ]
    package static func bundledURL(_ name: String) -> URL? {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "fugue", !parts[1].isEmpty,
            parts[1].utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
        else { return nil }
        return PixelUI.bundle.url(forResource: String(parts[1]), withExtension: "png", subdirectory: "CommandArt/" + String(parts[0]))
    }
    package static let aliases: [String: String] = [
        "arrow.backward": "arrow.left", "arrow.up.forward": "arrow.up.right",
        "arrow.clockwise": "rotate.right", "arrow.counterclockwise": "rotate.left",
        "arrow.trianglehead.2.clockwise": "arrow.triangle.2.circlepath",
        "play": "play.fill", "stop": "stop.fill", "arrowtriangle.right.fill": "play.fill",
        "arrow.up.doc": "square.and.arrow.up", "square.and.arrow.down.on.square": "square.and.arrow.down",
        "arrow.up.left.and.arrow.down.right.square": "arrow.up.left.and.arrow.down.right",
        "cube.fill": "cube", "square.stack.3d.up.fill": "square.stack.3d.up",
        "location.fill": "location", "person.fill": "person", "pawprint.fill": "pawprint",
        "shield.fill": "shield", "pin": "pin.fill", "heart": "heart.fill", "flame": "flame.fill",
    ]

    private static let artwork: [String: PixelActionSymbol] = [
        "heart.fill": .init(.texture("gui/sprites/hud/heart/full")),
        "flame.fill": .init(.texture("gui/sprites/container/furnace/lit_progress")),
        "person": .init(.texture("gui/sprites/icon/accessibility")),
        "shield": .init(.texture("mob_effect/resistance")),
        "pause.fill": .init(.glyph("⏸")),
        "arrow.up": .init(.glyph("↑")),
        "arrow.down": .init(.glyph("↓")),
        "pawprint": .init(.bundled("fugue/animal-dog")),
        "speaker.slash.fill": .init(.bundled("fugue/speaker-volume-control-mute")),
    ]
}
