import AppKit

@MainActor final class ApplicationMenu: NSObject, NSMenuDelegate {
    let root = NSMenu()
    private let session: EditorSession
    private var contents: [String: (NSMenu) -> Void] = [:]

    init(session: EditorSession) {
        self.session = session
        super.init()
        section("Structura") { menu in
            menu.addItem(withTitle: "About Structura",action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Hide Structura",action: #selector(NSApplication.hide(_:)),keyEquivalent: "h")
            menu.addItem(withTitle: "Show All",action: #selector(NSApplication.unhideAllApplications(_:)),keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Structura",action: #selector(NSApplication.terminate(_:)),keyEquivalent: "q")
        }
        section("File",build: file)
        section("Edit",build: edit)
        section("World",build: world)
        section("View",build: view)
        section("Resources",build: resources)
        section("Window") { menu in
            menu.addItem(withTitle: "Minimize",action: #selector(NSWindow.performMiniaturize(_:)),keyEquivalent: "m")
            menu.addItem(withTitle: "Zoom",action: #selector(NSWindow.performZoom(_:)),keyEquivalent: "")
        }
        section("Help") { [session] menu in
            self.add("Controls and keys…",to: menu) { session.sheet = .controls }
            self.add("Issues…",to: menu) { session.sheet = .issues }
            self.add("Copy performance report",to: menu) { session.copyPerformanceReport() }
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

    @discardableResult private func add(_ title: String,to menu: NSMenu,key: String = "",enabled: Bool = true,checked: Bool? = nil,action: @escaping () -> Void) -> NSMenuItem {
        let item = CommandMenuItem(title: title,key: key,action: action)
        item.available = enabled
        if let checked { item.state = checked ? .on : .off }
        menu.addItem(item)
        return item
    }

    private func submenu(_ title: String,in menu: NSMenu,build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title,action: nil,keyEquivalent: "")
        let child = NSMenu(title: title)
        build(child)
        item.submenu = child
        menu.addItem(item)
    }

    private func file(_ menu: NSMenu) {
        add("Open…",to: menu,key: "o") { self.session.chooseWorld() }
        let editing = session.editing
        let ready = editing != nil && editing?.busy == false && editing?.fileBusy == false
        add("Save",to: menu,key: "s",enabled: ready) { editing?.save() }
        add(editing?.structure == nil ? "Save copy…" : "Save as…",to: menu,enabled: ready) { editing?.saveCopy() }
        menu.addItem(.separator())
        add("Import structure…",to: menu,enabled: ready) { editing?.importStructure() }
        add("Export structure…",to: menu,enabled: ready && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.exportSelection() }
        add("Export 3D model…",to: menu,enabled: ready && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.exportModel() }
        menu.addItem(.separator())
        add("Backups…",to: menu,enabled: ready) { self.session.sheet = .backups }
        if !session.legacyDrafts.isEmpty || !session.preservedDrafts.isEmpty {
            submenu("Recover edits",in: menu) { child in
                for item in session.preservedDrafts {
                    submenu("Reapply \(item.actions) edits kept \(item.date.formatted(date: .abbreviated,time: .shortened))",in: child) { choices in
                        for choice in RecoveryChoice.allCases {
                            add(choice.rawValue,to: choices,enabled: ready) { editing?.recoverPreserved(item,choice: choice) }
                        }
                    }
                }
                for item in session.legacyDrafts { add(item.name,to: child) { self.session.recoverDraft(item) } }
            }
        }
    }

    private func edit(_ menu: NSMenu) {
        if NSApp?.keyWindow?.firstResponder is NSTextView {
            for (title,selector,key) in [("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select all","selectAll:","a")] {
                menu.addItem(withTitle: title,action: NSSelectorFromString(selector),keyEquivalent: key)
            }
            return
        }
        let editing = session.editing
        let ready = editing != nil && editing?.busy == false
        let temporary = editing?.preview != nil || editing?.strokeActive == true
        add(temporary ? "Cancel preview" : "Undo",to: menu,key: "z",enabled: ready && (temporary || editing?.canUndo == true)) {
            if temporary { editing?.cancel() } else { editing?.undo() }
        }
        add("Redo",to: menu,key: "Z",enabled: ready && !temporary && editing?.canRedo == true) { editing?.redo() }
        menu.addItem(.separator())
        add("Copy selection",to: menu,key: "c",enabled: ready && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.copy() }
        add("Move selection…",to: menu,key: "x",enabled: ready && editing?.selection != nil) { editing?.copy(move: true) }
        add("Paste",to: menu,key: "v",enabled: ready) { editing?.paste() }
        add("Delete selection",to: menu,key: "\u{8}",enabled: ready && editing?.selection != nil && !temporary) { editing?.deleteSelection() }
        add("Clear selection",to: menu,enabled: ready && (editing?.selection != nil || editing?.virtualStructure != nil)) { editing?.clear() }
    }

    private func world(_ menu: NSMenu) {
        add("Players…",to: menu,enabled: session.players.world != nil) { self.session.sheet = .players }
        add("Find nearby object…",to: menu,enabled: session.editing != nil) { self.session.sheet = .nearby }
        menu.addItem(.separator())
        for world in session.worldShortcuts { add(world.name,to: menu) { self.session.chooseShortcut(world.url) } }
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

    private func view(_ menu: NSMenu) {
        let ready = session.editing != nil
        add(session.maps.shown ? "Close map (M)" : "Open map (M)",to: menu,enabled: ready) { self.session.toggleMap() }
        add("Frame selection (F)",to: menu,enabled: ready) { self.session.frameSelection() }
        add("Go to coordinates…",to: menu,enabled: ready) { self.session.sheet = .goTo }
        menu.addItem(.separator())
        for (title,path) in [("Face shading",\ViewOptions.faceShading),("Ambient occlusion",\.ambientOcclusion),("Animate textures",\.animatedTextures),("Water and lava fog",\.fluidFog),("Show creatures",\.showsCreatures),("Chunk columns",\.chunkColumns),("Section grid",\.sectionGrid)] {
            add(title,to: menu,checked: session.viewOptions[keyPath: path]) { self.session.viewOptions[keyPath: path].toggle() }
        }
        if session.editing?.structure != nil { add("Structure bounds",to: menu,checked: session.showsBounds) { self.session.showsBounds.toggle() } }
    }

    private func resources(_ menu: NSMenu) {
        add("Minecraft reference…",to: menu,enabled: session.editing?.exportMaterials?.guide != nil) { self.session.sheet = .reference }
        menu.addItem(.separator())
        add(session.client.map { "Textures: Minecraft "+MinecraftClient.version(of: $0) } ?? "Minecraft textures not found",to: menu,enabled: false) {}
        add("Choose Minecraft client…",to: menu) { self.session.chooseClient() }
        add("Use installed Minecraft",to: menu,enabled: session.chosenClient != nil) { self.session.useInstalledClient() }
        menu.addItem(.separator())
        add("Add resource pack…",to: menu) { self.session.chooseResourcePack() }
        for pack in session.resourcePacks { add(pack.lastPathComponent,to: menu,enabled: false) {} }
        add("Use vanilla resources",to: menu,enabled: !session.resourcePacks.isEmpty) { self.session.clearResourcePacks() }
    }
}

@MainActor private final class CommandMenuItem: NSMenuItem, NSMenuItemValidation {
    var available = true
    private let perform: () -> Void

    init(title: String,key: String,action: @escaping () -> Void) {
        perform = action
        super.init(title: title,action: #selector(invoke),keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { if available { perform() } }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { available }
}
