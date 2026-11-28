import Foundation

package struct PixelActionSymbol: Hashable, Sendable {
    package enum Source: Hashable, Sendable {
        case texture(String)
        case item(String, fallback: String)
        case glyph(String)
        case bundled(String)
        case system
    }
    package let source: Source
    package let badge: Source?
    package let fallback: Source?
    package let copies: Int
    package let grid: Int
    package let turn: Int
    package init(_ source: Source, badge: Source? = nil, fallback: Source? = nil, copies: Int = 1, grid: Int = 1, turn: Int = 0) {
        self.source = source
        self.badge = badge
        self.fallback = fallback
        self.copies = copies
        self.grid = grid
        self.turn = turn
    }
}

package enum PixelActionSymbols {
    package static var names: Set<String> { canonicalNames.union(aliases.keys) }
    package static var canonicalNames: Set<String> { Set(artwork.keys) }
    package static var sources: Set<PixelActionSymbol.Source> { Set(artwork.values.flatMap { [$0.source] + [$0.badge, $0.fallback].compactMap { $0 } }) }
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
        guard parts.count == 2, ["menu", "fugue"].contains(String(parts[0])), !parts[1].isEmpty,
            parts[1].utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
        else { return nil }
        return PixelUI.bundle.url(forResource: String(parts[1]), withExtension: "png", subdirectory: "CommandArt/" + String(parts[0]))
    }
    package static let aliases: [String: String] = [
        "arrow.backward": "arrow.left", "arrow.up.forward": "arrow.up.right",
        "arrow.clockwise": "rotate.right", "arrow.counterclockwise": "rotate.left",
        "arrow.trianglehead.2.clockwise": "arrow.triangle.2.circlepath", "repeat": "arrow.triangle.2.circlepath",
        "play": "play.fill", "stop": "stop.fill", "arrowtriangle.right.fill": "play.fill",
        "arrow.up.doc": "square.and.arrow.up", "square.and.arrow.down.on.square": "square.and.arrow.down",
        "arrow.up.left.and.arrow.down.right.square": "arrow.up.left.and.arrow.down.right",
        "cube.fill": "cube", "square.stack.3d.up.fill": "square.stack.3d.up",
        "location.fill": "location", "person.fill": "person", "pawprint.fill": "pawprint",
        "shield.fill": "shield", "pin": "pin.fill", "heart": "heart.fill", "flame": "flame.fill",
    ]

    private static let artwork: [String: PixelActionSymbol] = [
        "cursorarrow": .init(.bundled("fugue/cursor")),
        "paintbrush": .init(.texture("item/brush")),
        "paintbrush.pointed": .init(.bundled("fugue/arrow-switch")),
        "eraser": .init(.bundled("fugue/eraser")),
        "mountain.2": .init(.item("minecraft:grass_block", fallback: "block/grass_block_side")),
        "magnifyingglass": .init(.texture("gui/sprites/icon/search"), fallback: .bundled("fugue/magnifier")),
        "cube.transparent": .init(.system),
        "puzzlepiece.extension": .init(.system),
        "structura.items": .init(.texture("item/diamond")),
        "structura.blockdata": .init(.item("minecraft:command_block", fallback: "block/command_block_front")),
        "structura.pack": .init(.bundled("fugue/box")),
        "structura.names": .init(.texture("item/name_tag")),
        "book": .init(.texture("item/knowledge_book")),
        "eye": .init(.bundled("fugue/eye")),
        "bolt.fill": .init(.glyph("⚡")),
        "checkmark": .init(.texture("gui/sprites/container/beacon/confirm"), fallback: .bundled("fugue/tick")),
        "xmark": .init(.texture("gui/sprites/container/beacon/cancel"), fallback: .bundled("fugue/cross")),
        "arrow.uturn.backward": .init(.bundled("menu/undo")),
        "arrow.uturn.forward": .init(.bundled("menu/redo")),
        "structura.save": .init(.bundled("menu/save")),
        "camera.viewfinder": .init(.bundled("fugue/layer-resize-actual")),
        "trash": .init(.bundled("menu/delete")),
        "doc.on.doc": .init(.bundled("menu/copy")),
        "doc.on.clipboard": .init(.bundled("menu/paste")),
        "plus.square.on.square": .init(.bundled("menu/copy"), badge: .bundled("fugue/plus-small")),
        "move.3d": .init(.bundled("menu/move")),
        "curlybraces": .init(.glyph("{}")),
        "slider.horizontal.3": .init(.bundled("fugue/gear")),
        "shippingbox": .init(.item("minecraft:chest", fallback: "block/oak_planks")),
        "sun.max": .init(.glyph("☀")),
        "clock": .init(.texture("item/clock_16")),
        "lightbulb": .init(.system),
        "cloud": .init(.system),
        "cloud.fog": .init(.system),
        "drop": .init(.system),
        "airplane": .init(.texture("item/elytra")),
        "play.fill": .init(.glyph("▶")),
        "pause.fill": .init(.glyph("⏸")),
        "plus": .init(.glyph("+")),
        "minus": .init(.glyph("−")),
        "chevron.left": .init(.glyph("◀")),
        "chevron.right": .init(.glyph("▶")),
        "arrow.left": .init(.glyph("←")),
        "tree": .init(.bundled("fugue/node")),
        "arrow.right": .init(.glyph("→")),
        "arrow.up": .init(.glyph("↑")),
        "arrow.down": .init(.glyph("↓")),
        "arrow.up.right": .init(.bundled("fugue/arrow-045")),
        "arrow.left.and.right": .init(.glyph("↔")),
        "arrow.up.and.down": .init(.glyph("⇵")),
        "arrow.up.to.line": .init(.bundled("fugue/arrow-stop-090")),
        "arrow.down.to.line": .init(.bundled("fugue/arrow-stop-270")),
        "arrow.up.circle": .init(.glyph("○"), badge: .glyph("↑")),
        "arrow.triangle.branch": .init(.bundled("fugue/node"), badge: .glyph("↑")),
        "arrow.turn.down.right": .init(.glyph("└→")),
        "arrow.up.left.and.arrow.down.right": .init(.bundled("fugue/arrow-out")),
        "arrow.down.right.and.arrow.up.left": .init(.bundled("fugue/arrow-in")),
        "arrow.up.right.square": .init(.bundled("fugue/external")),
        "rotate.right": .init(.bundled("fugue/arrow-circle")),
        "rotate.left": .init(.bundled("fugue/arrow-circle-225-left")),
        "arrow.triangle.2.circlepath": .init(.bundled("fugue/arrow-circle-double")),
        "clock.arrow.circlepath": .init(.texture("item/clock_16"), badge: .glyph("←")),
        "chevron.down": .init(.glyph("▼")),
        "equal": .init(.glyph("=")),
        "circle": .init(.glyph("○")),
        "circle.fill": .init(.glyph("●")),
        "stop.fill": .init(.glyph("■")),
        "square": .init(.glyph("□")),
        "square.dashed": .init(.bundled("fugue/selection")),
        "plus.square": .init(.glyph("□"), badge: .glyph("+")),
        "square.grid.2x2": .init(.texture("gui/sprites/container/slot"), grid: 2),
        "square.grid.3x3": .init(.texture("gui/sprites/container/slot"), grid: 3),
        "grid": .init(.texture("gui/sprites/container/slot"), grid: 3),
        "rectangle.on.rectangle": .init(.bundled("fugue/ui-layered-pane")),
        "sidebar.left": .init(.bundled("fugue/ui-layout-panel")),
        "list.bullet": .init(.glyph("☰")),
        "line.3.horizontal.decrease": .init(.bundled("fugue/funnel")),
        "cube": .init(.item("minecraft:stone", fallback: "block/stone")),
        "square.3.layers.3d": .init(.item("minecraft:smooth_stone_slab", fallback: "block/smooth_stone"), copies: 3),
        "square.stack.3d.up": .init(.bundled("fugue/layers-stack")),
        "folder": .init(.bundled("menu/open")),
        "archivebox": .init(.item("minecraft:barrel", fallback: "block/barrel_side")),
        "house": .init(.bundled("fugue/home")),
        "building.2": .init(.bundled("fugue/building")),
        "doc.badge.plus": .init(.bundled("fugue/document--plus")),
        "doc.badge.gearshape": .init(.bundled("menu/copy"), badge: .bundled("fugue/broom")),
        "square.and.pencil": .init(.bundled("fugue/document--pencil")),
        "pencil": .init(.bundled("fugue/pencil")),
        "square.and.arrow.up": .init(.bundled("fugue/document-export")),
        "square.and.arrow.down": .init(.bundled("fugue/document-import")),
        "tray.and.arrow.down": .init(.bundled("menu/import")),
        "shippingbox.and.arrow.backward": .init(.item("minecraft:stone", fallback: "block/stone"), badge: .glyph("↑")),
        "crop": .init(.bundled("fugue/image-crop")),
        "selection.pin.in.out": .init(.bundled("fugue/selection-select")),
        "viewfinder": .init(.bundled("fugue/layer-resize-actual")),
        "scope": .init(.glyph("◎")),
        "cursorarrow.motionlines": .init(.bundled("fugue/cursor"), badge: .bundled("menu/move")),
        "camera": .init(.bundled("fugue/camera")),
        "eyedropper": .init(.bundled("fugue/pipette-color")),
        "plus.magnifyingglass": .init(.texture("gui/sprites/icon/search"), badge: .glyph("+")),
        "minus.magnifyingglass": .init(.texture("gui/sprites/icon/search"), badge: .glyph("−")),
        "arrow.up.left.and.down.right.magnifyingglass": .init(.texture("gui/sprites/icon/search"), badge: .glyph("⧈")),
        "questionmark.circle": .init(.bundled("menu/help")),
        "questionmark.square": .init(.bundled("menu/help")),
        "questionmark.square.dashed": .init(.bundled("menu/help")),
        "info.circle": .init(.texture("gui/sprites/icon/info"), fallback: .bundled("menu/info")),
        "checkmark.circle": .init(.glyph("☑")),
        "exclamationmark.triangle": .init(.system),
        "exclamationmark.triangle.fill": .init(.system),
        "chart.bar": .init(.bundled("fugue/chart")),
        "waveform.path": .init(.glyph("~")),
        "water.waves": .init(.system),
        "leaf": .init(.item("minecraft:oak_leaves", fallback: "block/oak_leaves")),
        "carrot": .init(.texture("item/carrot")),
        "sparkles": .init(.bundled("fugue/asterisk-yellow")),
        "wand.and.stars": .init(.bundled("fugue/broom")),
        "moon.stars": .init(.glyph("☽"), badge: .glyph("⭐")),
        "moon": .init(.glyph("☽")),
        "sunrise": .init(.texture("item/clock_04")),
        "sunset": .init(.texture("item/clock_28")),
        "globe": .init(.texture("gui/sprites/icon/link")),
        "map": .init(.bundled("fugue/map")),
        "location": .init(.texture("item/compass_16")),
        "location.circle": .init(.glyph("◎")),
        "pin.fill": .init(.bundled("fugue/pin")),
        "link": .init(.bundled("fugue/chain")),
        "point.3.connected.trianglepath.dotted": .init(.bundled("fugue/node")),
        "flag.checkered": .init(.bundled("fugue/flag")),
        "scalemass": .init(.bundled("fugue/balance")),
        "door.left.hand.closed": .init(.texture("item/oak_door")),
        "tshirt": .init(.item("minecraft:leather_chestplate", fallback: "item/leather_chestplate")),
        "person": .init(.texture("gui/sprites/icon/accessibility")),
        "person.crop.square": .init(.texture("gui/sprites/spectator/teleport_to_player")),
        "person.crop.rectangle": .init(.texture("gui/sprites/spectator/teleport_to_player")),
        "figure.stand": .init(.texture("item/armor_stand")),
        "pawprint": .init(.bundled("fugue/animal-dog")),
        "hare": .init(.texture("mob_effect/jump_boost")),
        "heart.fill": .init(.texture("gui/sprites/hud/heart/full")),
        "shield": .init(.texture("mob_effect/resistance")),
        "bolt.shield": .init(.item("minecraft:zombie_head", fallback: "item/iron_sword")),
        "bolt.heart": .init(.texture("mob_effect/health_boost")),
        "flame.fill": .init(.texture("gui/sprites/container/furnace/lit_progress")),
        "snow": .init(.glyph("❄")),
        "speaker.slash.fill": .init(.bundled("fugue/speaker-volume-control-mute")),
    ]
}
