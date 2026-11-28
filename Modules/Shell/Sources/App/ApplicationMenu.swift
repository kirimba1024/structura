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
        section("Tools") { [weak self] in self?.tools($0) }
        section("Selection") { [weak self] in self?.selection($0) }
        section("World") { [weak self] in self?.world($0) }
        section("View") { [weak self] in self?.view($0) }
        section("Resources") { [weak self] in self?.resources($0) }
        section("Window") { menu in
            menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        }
        section("Help") { [weak self] menu in
            guard let self else { return }
            let session = self.session
            self.add("Minecraft reference…", to: menu, enabled: session.editing?.exportMaterials?.guide != nil) { session.openWiki() }
            self.add("Controls and keys…", to: menu, allowInCollection: true) { session.sheet = .controls }
            self.add("Issues…", to: menu, allowInCollection: true) { session.sheet = .issues }
            self.add("Copy performance report", to: menu, allowInCollection: true) { session.copyPerformanceReport() }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        session.releaseInput()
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
                guard origin.openingStage == nil else { return (false, "Wait for the document to finish opening") }
                guard self.session === origin, origin.editing === editing else { return (false, "The active document changed; reopen this menu") }
                guard origin.workshop.isJigsawRoom == jigsawRoom else { return (false, "The active workspace changed; reopen this menu") }
                if !allowInCollection, let restriction = origin.workshop.documentCommandRestriction { return (false, restriction) }
                let allowed = enabled()
                guard allowed else { return (false, disabledReason()) }
                guard !origin.exit.busy, origin.sheet != .exit else { return (false, "Finish the pending close or save decision first") }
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
            case .editData, .editEntities, .individual: .properties
            case .studySelection: .info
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
        if session.workshop.isJigsawRoom {
            add("Open Jigsaw…", to: menu, key: "o") { session.openJigsawProject() }
            add("New variation", to: menu, icon: .newVariation, enabled: session.application.jigsaw.generationUnavailable == nil) {
                session.generateJigsawAssembly()
            }
            return
        }
        add("Open world…", to: menu, key: "o", icon: .open, allowInCollection: true) { session.chooseWorld() }
        add("Open structure…", to: menu, icon: .openStructure, allowInCollection: true) { rootSession.workshop.openFile() }
        add("Open Jigsaw…", to: menu, allowInCollection: true) { rootSession.openJigsawProject() }
        add("New structure", to: menu, key: "n", icon: .newStructure, allowInCollection: true) { rootSession.workshop.createEmpty() }
        let editing = session.editing
        let ready = { editing != nil && editing?.busy == false && editing?.fileBusy == false }
        command(.save, to: menu, key: "s")
        if editing?.structure != nil {
            add("Grow structure to selection…", to: menu, enabled: ready() && editing?.selection != nil && editing?.preview == nil) { editing?.growStructure() }
        }
        if case .player = session.saveOwner {
            command(.save, to: menu, title: EditorCommand.save.title(in: editing), saving: .document)
        }
        add(
            "Review changes…", to: menu,
            enabled: session.canReviewChanges
                && (editing?.objectModel.drafts.isDirty == true || !session.players.profilesForSaveAll.isEmpty || editing?.preview != nil
                    || editing?.playerPreview == true)
        ) { session.reviewNBTDrafts() }
        add("Saved files and fragments…", to: menu, enabled: editing != nil) { session.openTools(.files) }
        menu.addItem(.separator())
        add("Import structure…", to: menu, enabled: ready()) { session.importClipboard() }
        add("Export structure…", to: menu, enabled: ready() && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.exportSelection() }
        add("Export 3D model…", to: menu, enabled: ready() && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.exportModel() }
        menu.addItem(.separator())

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
            add("Copy selection", to: menu, key: "c", icon: .copy, enabled: ready() && (editing?.selection != nil || editing?.virtualStructure != nil)) {
                origin.copySelection()
            }
            add("Move selection…", to: menu, key: "x", icon: .move, enabled: ready() && editing?.selection != nil) { origin.copySelection(.move) }
            add("Paste", to: menu, key: "v", icon: .paste, enabled: ready() && origin.availableClipboard != nil) { origin.pasteClipboard() }
            command(.delete, to: menu, key: "\u{8}")
            let deselect = add("Deselect", to: menu, key: "a", enabled: ready() && origin.hasSelection) { origin.clearSelection() }
            deselect.keyEquivalentModifierMask = [.command, .shift]
        }
        if session.commandContext == .jigsaw { return }
        let session = session
        let editing = session.editing
        menu.addItem(.separator())
        command(.findObjects, to: menu)
        add("Document history…", to: menu, enabled: editing != nil) { session.openTools(.history) }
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
            add(
                session.returnDocumentTitle, to: menu, enabled: session.canChangeEditorMode,
                disabledReason: "Finish the current edit or dialog before returning"
            ) { session.showWorld() }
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
            add(world.available ? world.name : "Locate \(world.name)…", to: menu) { session.chooseShortcut(world.url, available: world.available) }
        }
        if !session.dimensions.isEmpty {
            menu.addItem(.separator())
            for dimension in session.dimensions {
                add(dimension.name, to: menu, checked: dimension.id == session.dimensionID) { session.chooseShortcut(dimension.storage) }
            }
        }
        guard let source = session.editing?.structure else { return }
        if let palettes = source.root["palettes"]?.items, palettes.count > 1 {
            submenu("Palette", in: menu) { child in
                for index in palettes.indices {
                    add("Palette \(index+1)", to: child, checked: index == source.paletteIndex) { session.chooseStructureView(paletteIndex: index) }
                }
            }
        }
        if let regions = try? LitematicFormat.regions(source.root), regions.count > 1 {
            submenu("Regions", in: menu) { child in
                add("All regions", to: child, checked: source.region == nil) { session.chooseStructureView() }
                for region in regions {
                    add(region.name, to: child, checked: source.region == region.name) { session.chooseStructureView(region: region.name) }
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
        add("Selection shape and connectivity…", to: menu, icon: .selectionOptions, enabled: blocks) {
            session.openTools(.selection)
        }
        add("Extend layer…", to: menu, enabled: blocks) { session.openTools(.extrusion) }
        add("Ground and dome…", to: menu, icon: .groundDome, enabled: blocks) { session.openTools(.generation) }
        add(session.isIsolatedWorkspace ? "Structure cleanup…" : "Clean a copy in Isolate…", to: menu, icon: .cleanup, enabled: blocks) {
            session.openTools(.cleanup)
        }
        menu.addItem(.separator())
        command(
            .editData, to: menu,
            title: blocks && (editing?.selection?.volume ?? 0) > 1 ? "Properties of block at A…" : WorkspaceCommand.editData.title)
        if editing?.selectedEntity == nil { command(.editEntities, to: menu) }
        menu.addItem(.separator())
        add("Copy to Isolate…", to: menu, icon: .copyToIsolate, enabled: session.canIsolateSelection, disabledReason: session.isolateSelectionUnavailable) {
            session.isolateSelection()
        }
    }

    private func view(_ menu: NSMenu) {
        let session = session
        if session.commandContext == .jigsaw {
            add("Fit assembly", to: menu) { session.fitJigsawAssembly() }
            return
        }
        let ready = session.editing != nil
        add(session.sidePanelsShown ? "Hide side panels" : "Show side panels", to: menu, key: "\\", enabled: ready && !session.maps.shown) {
            session.toggleSidePanels()
        }
        if !session.isLocalWorkspace {
            add(session.maps.shown || session.atlasShown ? "Close map (M)" : "Open map (M)", to: menu, enabled: ready) { session.toggleMap() }
        }
        add("Frame selection (F)", to: menu, icon: .frameSelection, enabled: ready) { session.frameSelection() }
        if !session.isLocalWorkspace { add("Go to coordinates…", to: menu, icon: .goTo, enabled: ready) { session.sheet = .goTo } }
        menu.addItem(.separator())
        if !session.isLocalWorkspace {
            add("Lighting…", to: menu, icon: .lighting, enabled: ready) {
                session.showScene()
                session.lightingShown = true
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
            ("Show creatures", \.showsCreatures),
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
        add(session.client.map { "Textures: Minecraft " + MinecraftClient.version(of: $0) } ?? "Minecraft textures not found", to: menu, enabled: false) {}
        add("Choose Minecraft client…", to: menu) { session.chooseClient() }
        add("Use installed Minecraft", to: menu, enabled: session.chosenClient != nil) { session.useInstalledClient() }
        menu.addItem(.separator())
        add("Add resource pack…", to: menu, icon: .resourcePacks) { session.chooseResourcePack() }
        for pack in session.resourcePacks { add(pack.lastPathComponent, to: menu, enabled: false) {} }
        add("Use vanilla resources", to: menu, enabled: !session.resourcePacks.isEmpty) { session.clearResourcePacks() }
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
