import Voxel
import Meshing
import Formats
import Assets
import Rendering
import AppKit

@MainActor final class ApplicationMenu: NSObject, NSMenuDelegate {
    let root = NSMenu()
    private let rootSession: DocumentSession
    private var session: DocumentSession { rootSession.workshop.documentForPresentation ?? rootSession }
    private var contents: [String: (NSMenu) -> Void] = [:]

    init(session: DocumentSession) {
        rootSession = session
        super.init()
        section("Structura") { menu in
            let about = menu.addItem(withTitle: "About Structura",action: #selector(CommandArtworkCredits.show(_:)),keyEquivalent: "")
            about.target = CommandArtworkCredits.shared
            menu.addItem(.separator())
            menu.addItem(withTitle: "Hide Structura",action: #selector(NSApplication.hide(_:)),keyEquivalent: "h")
            menu.addItem(withTitle: "Show All",action: #selector(NSApplication.unhideAllApplications(_:)),keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Structura",action: #selector(NSApplication.terminate(_:)),keyEquivalent: "q")
        }
        section("File",build: file)
        section("Edit",build: edit)
        section("Blocks",build: blocks)
        section("Objects",build: objects)
        section("History",build: history)
        section("World",build: world)
        section("View",build: view)
        section("Resources",build: resources)
        section("Window") { menu in
            menu.addItem(withTitle: "Minimize",action: #selector(NSWindow.performMiniaturize(_:)),keyEquivalent: "m")
            menu.addItem(withTitle: "Zoom",action: #selector(NSWindow.performZoom(_:)),keyEquivalent: "")
        }
        section("Help") { menu in
            self.add("Controls and keys…",to: menu,allowInCollection: true) { self.session.sheet = .controls }
            self.add("Issues…",to: menu,allowInCollection: true) { self.session.sheet = .issues }
            self.add("Copy performance report",to: menu,allowInCollection: true) { self.session.copyPerformanceReport() }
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

    private func section(_ title: String,build: @escaping (NSMenu) -> Void) {
        let menu = NSMenu(title: title)
        menu.delegate = self
        contents[title] = build
        build(menu)
        let item = NSMenuItem(title: title,action: nil,keyEquivalent: "")
        item.submenu = menu
        root.addItem(item)
    }

    @discardableResult private func add(_ title: String,to menu: NSMenu,key: String = "",allowInCollection: Bool = false,enabled: @autoclosure @escaping () -> Bool = true,
                                       disabledReason: @autoclosure @escaping () -> String? = nil,checked: Bool? = nil,action: @escaping () -> Void) -> NSMenuItem {
        let origin = session,editing = origin.editing,jigsawRoom = origin.workshop.isJigsawRoom
        let item = CommandMenuItem(title: title,key: key,availability: { [weak self,weak origin,weak editing] in
            guard let self,let origin else { return (false,"Reopen the menu for the active document") }
            guard !origin.closing else { return (false,"This document is closing") }
            guard origin.openingStage == nil else { return (false,"Wait for the document to finish opening") }
            guard self.session === origin,origin.editing === editing else { return (false,"The active document changed; reopen this menu") }
            guard origin.workshop.isJigsawRoom == jigsawRoom else { return (false,"The active workspace changed; reopen this menu") }
            if !allowInCollection,let restriction = origin.workshop.documentCommandRestriction { return (false,restriction) }
            let allowed = enabled()
            return (allowed,allowed ? nil : disabledReason())
        },action: action)
        if let checked { item.state = checked ? .on : .off }
        menu.addItem(item)
        return item
    }

    private func command(_ command: WorkspaceCommand,to menu: NSMenu,title: String? = nil) {
        add(title ?? command.title,to: menu,enabled: command.enabled(in: self.session)) { command.perform(in: self.session) }
    }

    private func command(_ command: EditorCommand,to menu: NSMenu,title: String? = nil,key: String = "") {
        let origin = session,owner = origin.saveOwner
        add(title ?? command.title(in: origin),to: menu,key: key,enabled: (command != .save || origin.saveOwner == owner) && command.enabled(in: origin),
            disabledReason: command == .save && origin.saveOwner != owner ? "The save target changed; reopen this menu" : command.disabledReason(in: origin)) {
            guard command != .save || origin.saveOwner == owner else { return }
            command.perform(in: origin)
        }
    }

    private func submenu(_ title: String,in menu: NSMenu,build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title,action: nil,keyEquivalent: "")
        let child = NSMenu(title: title)
        build(child)
        item.submenu = child
        menu.addItem(item)
    }

    private func file(_ menu: NSMenu) {
        if session.workshop.isJigsawRoom {
            add("New jigsaw project…",to: menu,key: "n") { self.session.showNewJigsawProject() }
            add("Open jigsaw project…",to: menu,key: "o") { self.session.openJigsawProject() }
            command(.save,to: menu,key: "s")
            menu.addItem(.separator())
            add("Import datapack…",to: menu) { self.session.importJigsawPack() }
            add("Export datapack…",to: menu,enabled: self.session.application.jigsaw.project != nil) { self.session.exportJigsaw(modResources: false) }
            add("Export mod resources…",to: menu,enabled: self.session.application.jigsaw.project != nil) { self.session.exportJigsaw(modResources: true) }
            return
        }
        add("Open…",to: menu,key: "o",allowInCollection: true) { self.session.chooseWorld() }
        add("New structure…",to: menu,key: "n",allowInCollection: true) { self.rootSession.workshop.createEmpty() }
        let editing = session.editing
        let ready = { editing != nil && editing?.busy == false && editing?.fileBusy == false }
        command(.save,to: menu,key: "s")
        add("Review changes…",to: menu,enabled: self.session.canReviewChanges && (editing?.objectModel.drafts.isDirty == true || self.session.players.hasUnsavedChanges || editing?.preview != nil || editing?.playerPreview == true)) { self.session.reviewNBTDrafts() }
        add("Saved files and fragments…",to: menu,enabled: editing != nil) { self.session.openTools(.files) }
        menu.addItem(.separator())
        add("Import structure…",to: menu,enabled: ready()) { self.session.importClipboard() }
        add("Export structure…",to: menu,enabled: ready() && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.exportSelection() }
        add("Export 3D model…",to: menu,enabled: ready() && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.exportModel() }
        menu.addItem(.separator())

    }

    private func edit(_ menu: NSMenu) {
        if NSApp?.keyWindow?.firstResponder is NSTextView {
            for (title,selector,key) in [("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select all","selectAll:","a")] {
                menu.addItem(withTitle: title,action: NSSelectorFromString(selector),keyEquivalent: key)
            }
            return
        }
        let editing = session.editing
        let ready = { editing != nil && editing?.busy == false }
        let primary = EditorCommand.primary(in: session)
        let origin = session
        command(primary,to: menu,title: primary == .cancel ? "Cancel preview" : nil,key: "z")
        command(.redo,to: menu,key: "Z")
        if session.workshop.isJigsawRoom,!session.editsJigsawPart { return }
        menu.addItem(.separator())
        add("Copy selection",to: menu,key: "c",enabled: ready() && (editing?.selection != nil || editing?.virtualStructure != nil)) { origin.copySelection() }
        add("Move selection…",to: menu,key: "x",enabled: ready() && editing?.selection != nil) { origin.copySelection(.move) }
        add("Paste",to: menu,key: "v",enabled: ready() && editing?.clipboard != nil) { origin.pasteClipboard() }
        command(.delete,to: menu,key: "\u{8}")
        let deselect = add("Deselect",to: menu,key: "a",enabled: ready() && origin.hasSelection) { origin.clearSelection() }
        deselect.keyEquivalentModifierMask = [.command,.shift]
    }

    private func world(_ menu: NSMenu) {
        if session.isLocalWorkspace || session.workshop.isJigsawRoom {
            add(session.returnDocumentTitle,to: menu,enabled: self.session.canChangeEditorMode,
                disabledReason: "Finish the current edit or dialog before returning") { self.session.showWorld() }
            return
        }
        command(.diagnostics,to: menu)
        command(.players,to: menu)
        command(.findObjects,to: menu)
        menu.addItem(.separator())
        for world in session.catalog.worldShortcuts { add(world.name,to: menu) { self.session.chooseShortcut(world.url) } }
        if !session.dimensions.isEmpty {
            menu.addItem(.separator())
            for dimension in session.dimensions {
                add(dimension.name,to: menu,checked: dimension.id == session.dimensionID) { self.session.chooseShortcut(dimension.storage) }
            }
        }
        guard let source = session.editing?.structure else { return }
        if let palettes = source.root["palettes"]?.items,palettes.count > 1 {
            submenu("Palette",in: menu) { child in
                for index in palettes.indices {
                    add("Palette \(index+1)",to: child,checked: index == source.paletteIndex) { self.session.chooseStructureView(paletteIndex: index) }
                }
            }
        }
        if let regions = try? LitematicFormat.regions(source.root),regions.count > 1 {
            submenu("Regions",in: menu) { child in
                add("All regions",to: child,checked: source.region == nil) { self.session.chooseStructureView() }
                for region in regions { add(region.name,to: child,checked: source.region == region.name) { self.session.chooseStructureView(region: region.name) } }
            }
        }
    }

    private func blocks(_ menu: NSMenu) {
        if session.workshop.isJigsawRoom,!session.editsJigsawPart { return }
        let editing = session.editing
        for tool in PointerTool.allCases {
            add(tool.rawValue,to: menu,enabled: editing != nil && editing?.preview == nil && editing?.busy == false,
                checked: editing != nil && session.selectedPointerTool == tool) {
                    if self.session.editsJigsawPart { self.session.chooseJigsawTool(tool) }
                    else if self.session.isIsolatedWorkspace { self.session.chooseIsolateTool(tool) }
                    else { self.session.choosePointerTool(tool) }
                }
        }
        add("Replace selected blocks…",to: menu,enabled: editing?.selection != nil && editing?.selectedEntity == nil) { self.session.openTools(.blocks) }
        add("Apply immediately",to: menu,enabled: editing?.canChangeApplyMode == true,checked: editing?.brushModel.applyImmediately ?? false) { editing?.setApplyImmediately(!(editing?.brushModel.applyImmediately ?? false)) }
    }

    private func objects(_ menu: NSMenu) {
        if session.workshop.isJigsawRoom,!session.editsJigsawPart { return }
        command(.individual,to: menu)
        command(.structure,to: menu)
        menu.addItem(.separator())
        for value in [WorkspaceCommand.findObjects,.editData,.editEntities,.players] { command(value,to: menu) }
    }

    private func history(_ menu: NSMenu) {
        let editing = session.editing
        command(.undo,to: menu)
        command(.redo,to: menu)
        if session.workshop.isJigsawRoom,!session.editsJigsawPart { return }
        add("Document history…",to: menu,enabled: editing != nil) { self.session.openTools(.history) }
    }

    private func view(_ menu: NSMenu) {
        if session.workshop.isJigsawRoom,!session.editsJigsawPart {
            add("Fit graph",to: menu) { self.session.application.jigsaw.fitGraph() }
            return
        }
        let ready = session.editing != nil
        add(session.sidePanelsShown ? "Hide side panels" : "Show side panels",to: menu,key: "\\",enabled: ready && !self.session.maps.shown) { self.session.toggleSidePanels() }
        command(.studySelection,to: menu)
        if !session.isLocalWorkspace {
            add(session.maps.shown ? "Close map (M)" : "Open map (M)",to: menu,enabled: ready) { self.session.toggleMap() }
        }
        add("Frame selection (F)",to: menu,enabled: ready) { self.session.frameSelection() }
        if !session.isLocalWorkspace { add("Go to coordinates…",to: menu,enabled: ready) { self.session.sheet = .goTo } }
        menu.addItem(.separator())
        if !session.isLocalWorkspace {
            add("Lighting…",to: menu,enabled: ready) { self.session.showScene(); self.session.lightingShown = true }
            add("Water and lava fog",to: menu,checked: session.viewOptions.waterFogEnabled || session.viewOptions.lavaFogEnabled) {
                self.session.viewOptions.setFluidFog(!(self.session.viewOptions.waterFogEnabled || self.session.viewOptions.lavaFogEnabled))
            }
        }
        for (title,path) in [("Face shading",\ViewOptions.faceShading),("Ambient occlusion",\.ambientOcclusion),("Animate textures",\.animatedTextures),("Show creatures",\.showsCreatures)] {
            add(title,to: menu,checked: session.viewOptions[keyPath: path]) { self.session.viewOptions[keyPath: path].toggle() }
        }
        if !session.isLocalWorkspace {
            for (title,path) in [("Chunk columns",\ViewOptions.chunkColumns),("Section grid",\.sectionGrid)] {
                add(title,to: menu,checked: session.viewOptions[keyPath: path]) { self.session.viewOptions[keyPath: path].toggle() }
            }
        }
        if session.editing?.structure != nil { add("Structure bounds",to: menu,checked: session.showsBounds) { self.session.showsBounds.toggle() } }
    }

    private func resources(_ menu: NSMenu) {
        add("Minecraft reference…",to: menu,enabled: self.session.editing?.exportMaterials?.guide != nil) { self.session.sheet = .reference }
        menu.addItem(.separator())
        add(session.client.map { "Textures: Minecraft "+MinecraftClient.version(of: $0) } ?? "Minecraft textures not found",to: menu,enabled: false) {}
        add("Choose Minecraft client…",to: menu) { self.session.chooseClient() }
        add("Use installed Minecraft",to: menu,enabled: self.session.chosenClient != nil) { self.session.useInstalledClient() }
        menu.addItem(.separator())
        add("Add resource pack…",to: menu) { self.session.chooseResourcePack() }
        for pack in session.resourcePacks { add(pack.lastPathComponent,to: menu,enabled: false) {} }
        add("Use vanilla resources",to: menu,enabled: !self.session.resourcePacks.isEmpty) { self.session.clearResourcePacks() }
    }
}

@MainActor private final class CommandMenuItem: NSMenuItem, NSMenuItemValidation {
    private let availability: () -> (enabled: Bool,reason: String?)
    private let perform: () -> Void

    init(title: String,key: String,availability: @escaping () -> (enabled: Bool,reason: String?),action: @escaping () -> Void) {
        self.availability = availability
        perform = action
        super.init(title: title,action: #selector(invoke),keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { if availability().enabled { perform() } }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let value = availability()
        toolTip = value.reason
        return value.enabled
    }
}
