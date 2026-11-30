import AppKit
import Assets
import Editing
import Formats
import Meshing
import PixelUI
import Rendering
import Voxel

@MainActor final class ApplicationMenu: NSObject, NSMenuDelegate {
    let root = NSMenu()
    private let rootSession: DocumentSession
    var session: DocumentSession { rootSession.workshop.documentForPresentation ?? rootSession }
    private var contents: [String: (NSMenu) -> Void] = [:]

    init(session: DocumentSession, includesSections: Bool = true) {
        rootSession = session
        super.init()
        guard includesSections else { return }
        section("Structura") { menu in
            let about = menu.addItem(withTitle: "About Structura", action: #selector(CommandArtworkCredits.show(_:)), keyEquivalent: "")
            about.target = CommandArtworkCredits.shared
            menu.addItem(.separator())
            menu.addItem(withTitle: "Hide Structura", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            menu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Structura", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
        section("File") { [weak self] in self?.file($0) }
        section("Edit") { [weak self] in self?.edit($0, textEditor: NSApp?.keyWindow?.firstResponder as? NSTextView) }
        section("View") { [weak self] in self?.view($0) }
        section("Tools") { [weak self] in self?.tools($0) }
        section("Selection") { [weak self] in self?.selection($0) }
        section("World") { [weak self] in self?.world($0) }
        section("Resources") { [weak self] in self?.resources($0) }
        section("Window") { menu in
            menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        }
        section("Help") { [weak self] menu in
            guard let self else { return }
            let session = self.session
            self.add("Wiki…", to: menu, enabled: session.wikiUnavailable == nil, disabledReason: session.wikiUnavailable) { session.toggleTools(.wiki) }
            self.add("Controls and keys…", to: menu, allowInCollection: true) { session.sheet = .controls }
            self.add("Issues…", to: menu, allowInCollection: true) { session.sheet = .issues }
            self.add("Copy performance report", to: menu, allowInCollection: true) { session.copyPerformanceReport() }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        session.releaseInput(preservingPreview: true)
    }

    func menuNeedsUpdate(_ menu: NSMenu) { refresh(menu) }

    func refresh(_ menu: NSMenu) {
        guard let build = contents[menu.title] else { return }
        menu.removeAllItems()
        build(menu)
    }

    private func section(_ title: String, build: @escaping (NSMenu) -> Void) {
        let menu = NSMenu(title: title)
        menu.delegate = self
        contents[title] = build
        build(menu)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        root.addItem(item)
    }

    @discardableResult func add(
        _ title: String, to menu: NSMenu, key: String = "", icon: CommandIcon? = nil, hint: String? = nil, allowInCollection: Bool = false,
        enabled: @autoclosure @escaping () -> Bool = true,
        disabledReason: @autoclosure @escaping () -> String? = nil, checked: Bool? = nil, action: @escaping () -> Void
    ) -> NSMenuItem {
        let origin = session
        let editing = origin.editing
        let jigsawRoom = origin.workshop.isJigsawRoom
        let item = CommandMenuItem(
            title: title, key: key, hint: hint ?? title,
            availability: { [weak self, weak origin, weak editing] in
                guard let self, let origin else { return (false, "Reopen the menu for the active document") }
                guard !origin.closing else { return (false, "This document is closing") }
                guard origin.displayedOpeningStage == nil else { return (false, "Wait for the document to finish opening") }
                guard self.session === origin, origin.editing === editing else { return (false, "The active document changed; reopen this menu") }
                guard origin.workshop.isJigsawRoom == jigsawRoom else { return (false, "The active workspace changed; reopen this menu") }
                if !allowInCollection, let restriction = origin.workshop.documentCommandRestriction { return (false, restriction) }
                let allowed = enabled()
                guard allowed else { return (false, disabledReason()) }
                guard !origin.exit.busy, !origin.exit.confirmationShown else { return (false, "Finish the pending close or save decision first") }
                guard origin.sheet == nil else { return (false, "Close the current dialog before using this command") }
                return (true, nil)
            }, action: action)
        item.image = icon?.menuImage()
        if let checked { item.state = checked ? .on : .off }
        menu.addItem(item)
        return item
    }

    private func command(_ command: WorkspaceCommand, to menu: NSMenu, title: String? = nil, key: String = "") {
        let session = session
        let icon: CommandIcon? =
            switch command {
            case .findObjects: .search
            case .players: .players
            case .diagnostics: nil
            case .editData: .properties
            case .structure: .isolate
            case .selectionActions: .selectionActions
            }
        add(
            title ?? command.title, to: menu, key: key, icon: icon, hint: command.hint,
            enabled: command.enabled(in: session), disabledReason: command.disabledReason(in: session)
        ) { command.perform(in: session) }
    }

    @discardableResult func command(
        _ command: EditorCommand, to menu: NSMenu, title: String? = nil, key: String = "", saving requestedOwner: EditorSaveOwner? = nil
    ) -> NSMenuItem {
        let origin = session
        let owner = requestedOwner ?? origin.saveOwner
        let hint = command == .save && owner == .document ? command.hint(in: origin.editing) : command.hint(in: origin)
        return add(
            title ?? command.title(in: origin), to: menu, key: key, icon: CommandIcon(symbol: command.symbol), hint: hint,
            enabled: (command != .save || requestedOwner != nil || origin.saveOwner == owner) && command.disabledReason(in: origin, saving: owner) == nil,
            disabledReason: command == .save && requestedOwner == nil && origin.saveOwner != owner
                ? "The save target changed; reopen this menu" : command.disabledReason(in: origin, saving: owner)
        ) {
            guard command != .save || requestedOwner != nil || origin.saveOwner == owner else { return }
            command.perform(in: origin, saving: owner)
        }
    }

    private func submenu(_ title: String, in menu: NSMenu, build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let child = NSMenu(title: title)
        build(child)
        item.submenu = child
        menu.addItem(item)
    }

    private func file(_ menu: NSMenu) {
        let session = session
        let rootSession = rootSession
        let isJigsaw = session.workshop.isJigsawRoom
        let openingAllowed =
            !session.workshop.preparingEditor && !session.workshop.busy && !session.application.jigsawCommandBusy
            && !session.application.jigsaw.busy && !session.application.resourcesChanging
        add("Open world…", to: menu, key: isJigsaw ? "" : "o", icon: .open, allowInCollection: true, enabled: openingAllowed) {
            session.chooseWorld()
        }
        add("Open structure…", to: menu, icon: .openStructure, allowInCollection: true, enabled: openingAllowed) {
            rootSession.workshop.openFile()
        }
        add("Open Jigsaw…", to: menu, key: isJigsaw ? "o" : "", icon: .jigsaw, allowInCollection: true, enabled: openingAllowed) {
            session.openJigsawProject()
        }
        add("New structure", to: menu, key: "n", icon: .newStructure, allowInCollection: true, enabled: openingAllowed) {
            rootSession.workshop.createEmpty()
        }
        recents(menu, enabled: openingAllowed)
        for kind in RecentDocument.Kind.allCases {
            add(kind.findTitle + "…", to: menu, enabled: openingAllowed) {
                session.releaseInput(preservingPreview: true)
                session.fileDiscoveryKind = kind
                session.sheet = .findFiles
            }
        }
        if isJigsaw {
            menu.addItem(.separator())
            add("Open example layout", to: menu, icon: .jigsaw, enabled: openingAllowed) { rootSession.openJigsawExample() }
            add("Minecraft examples…", to: menu, enabled: openingAllowed) { rootSession.showMinecraftJigsawExamples() }
            return
        }
        add("Structures…", to: menu, icon: .structures, allowInCollection: true) { rootSession.workshop.browseCollection() }
        let editing = session.editing
        command(.save, to: menu, key: "s")
        if case .player = session.saveOwner {
            command(.save, to: menu, title: EditorCommand.save.title(in: editing), saving: .document)
        }
        add("Changed files…", to: menu, enabled: editing != nil) { session.toggleTools(.changedFiles) }
        structureContent(menu)
        menu.addItem(.separator())
        add(
            "Export structure…", to: menu, enabled: editing != nil && editing?.selectionExportUnavailable == nil,
            disabledReason: editing?.selectionExportUnavailable
        ) { editing?.exportSelection() }
        add(
            "Export 3D model…", to: menu, enabled: editing != nil && editing?.selectionExportUnavailable == nil,
            disabledReason: editing?.selectionExportUnavailable
        ) { editing?.exportModel() }
        menu.addItem(.separator())

    }

    private func recents(_ menu: NSMenu, enabled: Bool) {
        let session = session
        let recent = session.preferences.recentDocuments
        submenu("Recents", in: menu) { menu in
            if recent.isEmpty {
                add("No recent files", to: menu, enabled: false) {}
            }
            for entry in recent {
                let duplicate = recent.contains { $0.kind == entry.kind && $0.url != entry.url && $0.url.lastPathComponent == entry.url.lastPathComponent }
                let location = duplicate ? " — " + entry.url.deletingLastPathComponent().path : ""
                let icon: CommandIcon =
                    switch entry.kind {
                    case .world: .open
                    case .structure: .openStructure
                    case .jigsaw: .jigsaw
                    }
                let visibleURL: URL? =
                    if session.workshop.isJigsawRoom {
                        entry.kind == .jigsaw ? session.application.jigsaw.file : nil
                    } else if entry.kind == .structure {
                        session.editing?.isNewStructure == false ? session.editing?.structure?.file : nil
                    } else {
                        entry.kind == .world ? session.openedWorld : nil
                    }
                add(
                    "\(entry.kind.rawValue) · \(entry.url.lastPathComponent)\(location)", to: menu, icon: icon, hint: entry.url.path,
                    allowInCollection: true, enabled: enabled, checked: visibleURL?.standardizedFileURL.path == entry.url.path
                ) {
                    session.openRecent(entry)
                }
            }
        }
    }

    func edit(_ menu: NSMenu, textEditor: NSTextView?) {
        if let textEditor {
            menu.addItem(NativeTextUndo.undo.menuItem(in: textEditor))
            menu.addItem(NativeTextUndo.redo.menuItem(in: textEditor))
            for (title, selector, key, hint) in [
                ("Cut", "cut:", "x", "Cut text · ⌘X\nCopy the selected text to the clipboard and remove it from this field."),
                ("Copy", "copy:", "c", "Copy text · ⌘C\nCopy the selected text to the clipboard."),
                ("Paste", "paste:", "v", "Paste text · ⌘V\nInsert text from the clipboard in the focused field."),
                ("Select all", "selectAll:", "a", "Select all text · ⌘A\nSelect all text in the focused field."),
            ] {
                let item = menu.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
                item.toolTip = hint
            }
        } else {
            let editing = session.editing
            let ready = { editing != nil && editing?.busy == false }
            let origin = session
            command(.undo, to: menu, key: "z")
            command(.redo, to: menu, key: "Z")
            if EditorCommand.cancel.enabled(in: session) { command(.cancel, to: menu, title: "Cancel preview") }
            if session.commandContext == .jigsaw { return }
            menu.addItem(.separator())
            let copyUnavailable = { editing == nil ? "Open an active world or structure first" : editing?.copyUnavailable }
            add("Copy selection", to: menu, key: "c", icon: .copy, enabled: copyUnavailable() == nil, disabledReason: copyUnavailable()) {
                origin.copySelection()
            }
            let copyOptions = NSMenu(title: "Copy options")
            add("Trim empty margins", to: copyOptions, enabled: ready(), checked: editing?.trimCopyMargins == true) {
                editing?.trimCopyMargins.toggle()
            }
            let copyOptionsItem = menu.addItem(withTitle: "Copy options", action: nil, keyEquivalent: "")
            copyOptionsItem.submenu = copyOptions
            add("Move selection…", to: menu, key: "x", icon: .move, enabled: ready() && editing?.selection != nil) { origin.copySelection(.move) }
            add("Paste", to: menu, key: "v", icon: .paste, enabled: ready() && origin.availableClipboard != nil) { origin.pasteClipboard() }
            command(.delete, to: menu, key: "\u{8}")
            if origin.isIsolatedWorkspace {
                add(
                    "Select all", to: menu, key: "a", hint: "Select every cell inside this Isolate's current bounds.",
                    enabled: origin.canSelectWholeStructure
                ) { origin.selectWholeStructure() }
            }
            let deselect = add("Deselect", to: menu, key: "a", enabled: ready() && origin.hasSelection) { origin.clearSelection() }
            deselect.keyEquivalentModifierMask = [.command, .shift]
        }
        if session.commandContext == .jigsaw { return }
        let session = session
        let editing = session.editing
        menu.addItem(.separator())
        command(.findObjects, to: menu, key: "f")
        add("Document history…", to: menu, enabled: editing != nil) { session.toggleTools(.history) }
        menu.addItem(.separator())
        add(
            "Apply immediately", to: menu, enabled: editing != nil && session.applyModeDisabledReason == nil,
            disabledReason: session.applyModeDisabledReason, checked: editing?.brushModel.applyImmediately ?? false
        ) { session.setApplyImmediately(!(editing?.brushModel.applyImmediately ?? false)) }
    }

    private func world(_ menu: NSMenu) {
        let session = session
        if !session.isIsolatedWorkspace, session.commandContext != .jigsaw { command(.structure, to: menu) }
        if session.isLocalWorkspace || session.workshop.isJigsawRoom {
            if session.isIsolatedWorkspace {
                let target = session.workshop.isolationReturnDocument?.editing
                add(
                    target?.structure != nil ? "Place in source" : "Place in world", to: menu,
                    enabled: session.canChangeEditorMode && !session.workshop.busy && target != nil && target?.preview == nil
                        && target?.brushModel.strokeActive == false,
                    disabledReason: "Finish pending edits in the structure and destination before placing a copy"
                ) {
                    Task {
                        do { try await session.workshop.placeInDocument() } catch { session.issues.report(error.localizedDescription) }
                    }
                }
            }
            return
        }
        command(.diagnostics, to: menu)
        command(.players, to: menu)
        if let editing = session.editing, editing.structure == nil {
            add(
                "Create empty columns in selection", to: menu, enabled: !editing.busy && !editing.fileBusy && editing.preview == nil && editing.selection != nil
            ) { editing.createColumns() }
        }
        menu.addItem(.separator())
        for world in session.catalog.worldShortcuts {
            let sameName = session.catalog.worldShortcuts.filter { $0.name == world.name }.count > 1
            let name = sameName ? world.name + " · " + world.url.deletingLastPathComponent().path : world.name
            add(world.available ? name : "Locate \(name)…", to: menu) { session.chooseShortcut(world.url, available: world.available, kind: .world) }
        }
        if !session.dimensions.isEmpty {
            menu.addItem(.separator())
            for dimension in session.dimensions {
                add(dimension.name, to: menu, checked: dimension.id == session.dimensionID) { session.chooseShortcut(dimension.storage) }
            }
        }
    }

    private func structureContent(_ menu: NSMenu) {
        guard let source = session.editing?.structure, source.paletteCount > 1 || source.regionNames.count > 1 else { return }
        let session = session
        submenu("Structure content", in: menu) { content in
            if source.paletteCount > 1 {
                submenu("Palette", in: content) { palettes in
                    for index in 0..<source.paletteCount {
                        add(
                            "Palette \(index + 1)", to: palettes,
                            hint: "Reopen this structure with the selected palette. Unsaved changes are resolved before replacing the contents.",
                            checked: index == source.paletteIndex
                        ) { session.chooseStructureView(paletteIndex: index) }
                    }
                }
            }
            if source.regionNames.count > 1 {
                submenu("Regions", in: content) { regions in
                    add(
                        "All regions", to: regions,
                        hint: "Reopen all regions of this structure. Unsaved changes are resolved before replacing the contents.",
                        checked: source.region == nil
                    ) { session.chooseStructureView() }
                    for name in source.regionNames {
                        add(
                            name, to: regions,
                            hint: "Reopen this structure region. Unsaved changes are resolved before replacing the contents.",
                            checked: source.region == name
                        ) { session.chooseStructureView(region: name) }
                    }
                }
            }
        }
    }

    private func tools(_ menu: NSMenu) {
        let session = session
        if session.commandContext == .jigsaw { return }
        let editing = session.editing
        for tool in PointerTool.allCases {
            add(
                tool.rawValue, to: menu, enabled: editing != nil && editing?.preview == nil && editing?.busy == false,
                checked: editing != nil && session.selectedPointerTool == tool
            ) {
                if session.isIsolatedWorkspace {
                    session.chooseIsolateTool(tool)
                } else {
                    session.choosePointerTool(tool)
                }
            }
        }
    }

    private func selection(_ menu: NSMenu) {
        let session = session
        if session.commandContext == .jigsaw { return }
        let editing = session.editing
        command(.selectionActions, to: menu)
        menu.addItem(.separator())
        let blocks = editing?.selection != nil && editing?.selectedEntity == nil && editing?.selectedGroup == nil && editing?.virtualStructure == nil
        add("Replace selected blocks…", to: menu, icon: .replaceBlocks, enabled: blocks) { session.openTools(.blocks) }
        add("Selection options…", to: menu, icon: .selectionOptions, enabled: blocks) {
            session.openTools(.selection)
        }
        add("Ground and dome…", to: menu, icon: .groundDome, enabled: blocks) { session.openTools(.generation) }
        for section in ToolSection.structureTasks {
            let title = section.rawValue + (session.isIsolatedWorkspace ? "…" : " in Isolate…")
            let icon: CommandIcon? =
                switch section {
                case .cleanup: .cleanup
                case .shape: .shape
                case .layers: .materialLayers
                case .space: .protectedSpace
                default: nil
                }
            add(title, to: menu, icon: icon, enabled: blocks) { session.openTools(section) }
        }
        menu.addItem(.separator())
        command(.editData, to: menu)
        menu.addItem(.separator())
        add(
            DocumentSession.isolateSelectionTitle, to: menu, hint: DocumentSession.isolateSelectionTitle + "\n" + DocumentSession.isolateSelectionDetail,
            enabled: session.canIsolateSelection, disabledReason: session.isolateSelectionUnavailable
        ) {
            session.isolateSelection()
        }
    }

    private func view(_ menu: NSMenu) {
        let session = session
        if session.commandContext == .jigsaw { return }
        let ready = session.editing != nil
        add(session.sidePanelsShown ? "Hide side panels" : "Show side panels", to: menu, key: "\\", enabled: ready && !session.maps.shown) {
            session.toggleSidePanels()
        }
        if !session.isLocalWorkspace {
            add(session.maps.shown || session.atlasShown ? "Close map (M)" : "Open map (M)", to: menu, enabled: ready) { session.toggleMap() }
        }
        add("Frame selection (F)", to: menu, enabled: ready) { session.frameSelection() }
        if !session.isLocalWorkspace { add("Go to coordinates…", to: menu, enabled: ready) { session.sheet = .goTo } }
        menu.addItem(.separator())
        if !session.isLocalWorkspace {
            add("Lighting…", to: menu, enabled: ready) {
                session.toggleLighting()
            }
            add(
                "Water and lava fog", to: menu, enabled: session.editing?.navigatingHistory != true,
                disabledReason: "Wait for history navigation to finish", checked: session.viewOptions.waterFogEnabled || session.viewOptions.lavaFogEnabled
            ) {
                session.viewOptions.setFluidFog(!(session.viewOptions.waterFogEnabled || session.viewOptions.lavaFogEnabled))
            }
        }
        for (title, path) in [
            ("Face shading", \ViewOptions.faceShading), ("Ambient occlusion", \.ambientOcclusion), ("Animate textures", \.animatedTextures),
            ("Show entities", \.showsCreatures),
        ] {
            add(
                title, to: menu, enabled: session.editing?.navigatingHistory != true,
                disabledReason: "Wait for history navigation to finish", checked: session.viewOptions[keyPath: path]
            ) { session.viewOptions[keyPath: path].toggle() }
        }
        if !session.isLocalWorkspace {
            for (title, path) in [("Chunk columns", \ViewOptions.chunkColumns), ("Section grid", \.sectionGrid)] {
                add(
                    title, to: menu, enabled: session.editing?.navigatingHistory != true,
                    disabledReason: "Wait for history navigation to finish", checked: session.viewOptions[keyPath: path]
                ) { session.viewOptions[keyPath: path].toggle() }
            }
        }
    }

    private func resources(_ menu: NSMenu) {
        let session = session
        let textures = session.client.map { "Textures: Minecraft " + MinecraftClient.version(of: $0) } ?? "Minecraft textures not found"
        add(textures + (session.options.assets == nil ? "" : " · set by --assets"), to: menu, enabled: false) {}
        add(
            "Choose Minecraft client…", to: menu, enabled: session.application.clientChangeUnavailable == nil,
            disabledReason: session.application.clientChangeUnavailable
        ) {
            session.chooseClient()
        }
        add(
            "Use installed Minecraft", to: menu, enabled: session.chosenClient != nil && session.application.clientChangeUnavailable == nil,
            disabledReason: session.application.clientChangeUnavailable ?? "The installed client is already selected"
        ) { session.useInstalledClient() }
        menu.addItem(.separator())
        add(
            "Add resource pack…", to: menu, icon: .resourcePacks, enabled: !session.application.resourcesChanging,
            disabledReason: "Wait for resources to finish updating"
        ) {
            session.chooseResourcePack()
        }
        for pack in session.resourcePacks { add(pack.lastPathComponent, to: menu, enabled: false) {} }
        add(
            "Use vanilla resources", to: menu, enabled: !session.resourcePacks.isEmpty && !session.application.resourcesChanging,
            disabledReason: "Wait for resources to finish updating"
        ) { session.clearResourcePacks() }
    }
}

@MainActor final class CommandMenuItem: NSMenuItem, NSMenuItemValidation {
    private let hint: String
    private let availability: () -> (enabled: Bool, reason: String?)
    private let perform: () -> Void

    init(title: String, key: String, hint: String, availability: @escaping () -> (enabled: Bool, reason: String?), action: @escaping () -> Void) {
        self.hint = hint
        self.availability = availability
        perform = action
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
        toolTip = hint
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { if availability().enabled { perform() } }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let value = availability()
        toolTip = value.reason ?? hint
        return value.enabled
    }
}
