import AppKit

package enum CommandIcon: String, CaseIterable {
    case select
    case paint
    case erase
    case terrain
    case undo
    case redo
    case apply
    case cancel
    case save
    case move
    case copy
    case paste
    case pasteOptions = "paste-options"
    case placeCopy = "place-copy"
    case validateCopy = "validate-copy"
    case delete
    case replaceBlocks = "replace-blocks"
    case rotate
    case rotateLeft = "rotate-left"
    case mirror
    case properties
    case selectionActions = "selection-actions"
    case selectionOptions = "selection-options"
    case restoreSelection = "restore-selection"
    case bounds
    case connectedBlocks = "connected-blocks"
    case surface
    case exposedBlocks = "exposed-blocks"
    case groundDome = "ground-dome"
    case cleanup
    case shape
    case materialLayers = "material-layers"
    case protectedSpace = "protected-space"
    case newStructure = "new-structure"
    case open
    case openStructure = "open-structure"
    case files
    case structures
    case history
    case isolate
    case copyToIsolate = "copy-to-isolate"
    case jigsaw
    case newVariation = "new-variation"
    case resourcePacks = "resource-packs"
    case exportStructure = "export-structure"
    case exportModel = "export-model"
    case mainMenu = "main-menu"
    case quit
    case fly
    case frameSelection = "frame-selection"
    case goTo = "go-to"
    case zoomIn = "zoom-in"
    case zoomOut = "zoom-out"
    case map
    case worldAtlas = "world-atlas"
    case grid
    case contours
    case entityNames = "entity-names"
    case sidePanels = "side-panels"
    case isometric
    case mapCenter = "map-center"
    case mapFollowPlane = "map-follow-plane"
    case projection
    case slice
    case sliceOtherSide = "slice-other-side"
    case previewModel = "preview-model"
    case lighting
    case lightingNoon = "lighting-noon"
    case dawn
    case dusk
    case night
    case savedTime = "saved-time"
    case savedLight = "saved-light"
    case clouds
    case distanceFog = "distance-fog"
    case underwaterFog = "underwater-fog"
    case lavaFog = "lava-fog"
    case effectPreviews = "effect-previews"
    case search
    case wiki
    case info
    case help
    case issues
    case issuesLog = "issues-log"
    case performance
    case players
    case originalTextures = "original-textures"
    case inspect
    case refresh
    case pause
    case resume
    case stop
    case back
    case forward
    case chevronLeft = "chevron-left"
    case chevronRight = "chevron-right"
    case add
    case remove

    package var symbol: String { "command." + rawValue }

    package init?(symbol: String) {
        if symbol == "eraser" {
            self = .erase
        } else {
            guard symbol.hasPrefix("command.") else { return nil }
            self.init(rawValue: String(symbol.dropFirst("command.".count)))
        }
    }

    package var systemSymbol: String {
        switch self {
        case .select: "cursorarrow"
        case .paint: "paintbrush"
        case .erase: "eraser"
        case .terrain: "mountain.2"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .apply: "checkmark"
        case .cancel: "xmark"
        case .save: "square.and.arrow.down"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .pasteOptions: "slider.horizontal.3"
        case .placeCopy: "cube.transparent"
        case .validateCopy: "checkmark.shield"
        case .delete: "trash"
        case .replaceBlocks: "paintbrush.pointed"
        case .rotate: "rotate.right"
        case .rotateLeft: "rotate.left"
        case .mirror: "arrow.left.and.right"
        case .properties: "slider.horizontal.3"
        case .selectionActions: "list.bullet"
        case .selectionOptions: "selection.pin.in.out"
        case .restoreSelection: "selection.pin.in.out"
        case .bounds: "arrow.up.left.and.arrow.down.right"
        case .connectedBlocks: "link"
        case .surface: "square.3.layers.3d"
        case .exposedBlocks: "sun.max"
        case .groundDome: "oval.tophalf.filled"
        case .cleanup: "wand.and.stars"
        case .shape: "square.dashed"
        case .materialLayers: "square.stack.3d.up"
        case .protectedSpace: "shield"
        case .newStructure: "plus.square"
        case .open: "folder"
        case .openStructure: "cube"
        case .files: "folder"
        case .structures: "square.stack"
        case .history: "clock.arrow.circlepath"
        case .isolate: "cube.transparent"
        case .copyToIsolate: "square.on.square.dashed"
        case .jigsaw: "puzzlepiece.extension"
        case .newVariation: "dice"
        case .resourcePacks: "shippingbox"
        case .exportStructure: "square.and.arrow.up"
        case .exportModel: "shippingbox.and.arrow.backward"
        case .mainMenu: "house"
        case .quit: "power"
        case .fly: "airplane"
        case .frameSelection: "viewfinder"
        case .goTo: "location"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        case .map: "map"
        case .worldAtlas: "globe"
        case .grid: "grid"
        case .contours: "waveform.path"
        case .entityNames: "tag"
        case .sidePanels: "sidebar.left"
        case .isometric: "cube"
        case .mapCenter: "location"
        case .mapFollowPlane: "location.fill"
        case .projection: "rectangle.on.rectangle"
        case .slice: "square.3.layers.3d"
        case .sliceOtherSide: "arrow.left.and.right"
        case .previewModel: "cube"
        case .lighting: "sun.max"
        case .lightingNoon: "sun.max"
        case .dawn: "sunrise"
        case .dusk: "sunset"
        case .night: "moon.stars"
        case .savedTime: "clock"
        case .savedLight: "lightbulb"
        case .clouds: "cloud"
        case .distanceFog: "cloud.fog"
        case .underwaterFog: "drop"
        case .lavaFog: "flame.fill"
        case .effectPreviews: "sparkles"
        case .search: "magnifyingglass"
        case .wiki: "book"
        case .info: "info.circle"
        case .help: "questionmark.circle"
        case .issues: "exclamationmark.triangle"
        case .issuesLog: "list.bullet.rectangle"
        case .performance: "gauge"
        case .players: "person.2"
        case .originalTextures: "square.grid.2x2"
        case .inspect: "eye"
        case .refresh: "arrow.clockwise"
        case .pause: "pause.fill"
        case .resume: "play.fill"
        case .stop: "stop.fill"
        case .back: "arrow.left"
        case .forward: "arrow.right"
        case .chevronLeft: "chevron.left"
        case .chevronRight: "chevron.right"
        case .add: "plus"
        case .remove: "minus"
        }
    }

    @MainActor private static var images: [Self: NSImage] = [:]

    @MainActor package var template: NSImage? {
        if let image = Self.images[self] { return image }
        guard let url = PixelUI.bundle.url(forResource: rawValue + "-outline", withExtension: "pdf", subdirectory: "CommandArt/symbols"),
            let image = NSImage(contentsOf: url)
        else { return nil }
        image.isTemplate = true
        Self.images[self] = image
        return image
    }

    @MainActor package func menuImage() -> NSImage? {
        guard let source = template ?? NSImage(systemSymbolName: systemSymbol, accessibilityDescription: nil),
            let image = source.copy() as? NSImage
        else { return nil }
        image.size = NSSize(width: Appearance.inlineIconSize, height: Appearance.inlineIconSize)
        image.isTemplate = true
        return image
    }
}
