import Assets
import Concurrency
import DataUI
import Document
import Editing
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

enum ScenePaletteTab: String, CaseIterable, Sendable {
    case blocks = "Blocks"
    case entities = "Creatures"
    case items = "Items"
    case effects = "World effects"
    init(entity identifier: String) {
        self = identifier == "minecraft:item" ? .items : EntityEffect.supports(identifier) ? .effects : .entities
    }
    init(clipboard: BlockClipboard) {
        guard clipboard.isEntityOnly else {
            self = .blocks
            return
        }
        let tabs = (clipboard.entities ?? []).map { Self(entity: $0["id"]?.text ?? "") }
        self = tabs.allSatisfy { $0 == .items } ? .items : tabs.allSatisfy { $0 == .effects } ? .effects : .entities
    }
    var kind: IndividualKind { self == .blocks ? .block : self == .items ? .item : .entity }
    var catalogKind: ResourceCatalogKind { self == .blocks ? .block : self == .items ? .item : self == .effects ? .worldEffect : .entity }
    var prompt: String {
        switch self {
        case .blocks: "Choose a block"
        case .entities: "Choose a creature"
        case .items: "Choose an item"
        case .effects: "Choose a world effect"
        }
    }
    func accepts(_ entry: ResourceGuide.Entry) -> Bool {
        if self == .effects { return EntityEffect.supports(entry.id) }
        return entry.id != "minecraft:player" && (self != .entities || entry.id != "minecraft:item" && !EntityEffect.supports(entry.id))
    }
}

struct ScenePalette: View {
    let session: DocumentSession
    var embedded = false
    private var tab: ScenePaletteTab { session.paletteTab }

    init(session: DocumentSession, embedded: Bool = false) {
        self.session = session
        self.embedded = embedded
        session.preparePaletteBrowsers()
    }

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                HStack {
                    Text(session.isWorkshop ? "Build structure" : "Add to world")
                    Spacer(minLength: 0)
                    IconActionButton(
                        CommandIcon.cancel.symbol, title: "Close palette · Esc",
                        detail: "Return to Select in this document. Closing the catalog does not add its selected resource."
                    ) { session.choosePointerTool(.select) }
                }.padding(.horizontal, 12).padding(.top, 8)
            }
            if let browser = session.paletteBrowsers[tab] {
                ResourceBrowser(
                    browser: browser,
                    selected: tab == .blocks && session.editing?.paintClipboard == nil
                        ? (session.editing?.materialModel.blockIdentifier ?? "").components(separatedBy: "[")[0] : "",
                    showsHeader: false, embedded: embedded, canChoose: session.canChoosePalette,
                    types: [.block, .item, .entity, .worldEffect],
                    typeSelection: Binding(
                        get: { tab.catalogKind },
                        set: { value in
                            if let tab = ScenePaletteTab.allCases.first(where: { $0.catalogKind == value }) { session.choosePaletteTab(tab) }
                        }), canChangeType: session.canChangeEditorMode,
                    chooseFromCard: { entry in
                        session.choosePalette(entry.identifier, kind: tab.kind, closeBlockControls: embedded)
                    }
                ) { entry in
                    session.choosePalette(entry.identifier, kind: tab.kind)
                }.id(tab)
            }
            if tab == .effects {
                HStack(spacing: 4) {
                    Text("Visual previews").font(Appearance.note)
                    Spacer(minLength: 0)
                    IconActionButton(
                        session.effectPlayback.paused ? CommandIcon.resume.symbol : CommandIcon.pause.symbol,
                        title: session.effectPlayback.paused ? "Play effect previews" : "Pause effect previews",
                        detail: "Approximate animation without game simulation. Playback does not change saved data."
                    ) { session.effectPlayback.toggle() }
                    IconActionButton(
                        "arrow.counterclockwise", title: "Restart effect previews",
                        detail: "Play the approximate effect animations again from the beginning. Saved data stays unchanged."
                    ) { session.effectPlayback.restart() }
                }.padding(.horizontal, 8).padding(.bottom, 4)
                    .hoverHint("Effect previews\nApproximate animation without game simulation. Playback does not change saved data.")
            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }
}

extension DocumentSession {
    var palettePrompt: String? {
        paintCatalogShown && paletteTab != .blocks && editing?.isStamping != true && editing?.preview?.isPlacement != true ? paletteTab.prompt : nil
    }

    func choosePaletteTab(_ tab: ScenePaletteTab) {
        guard tab != paletteTab || !paintCatalogShown else { return }
        _ = beginPaintPlacement(tab)
    }

    @discardableResult func beginPaintPlacement(_ tab: ScenePaletteTab) -> Bool {
        guard canChangeEditorMode, let editing else { return false }
        endEditorMode()
        editing.placement.stopStamping()
        paletteTab = tab
        showScene(tool: .paint)
        editing.hoverBrush(at: nil)
        revealSidePanels()
        startSelecting()
        return true
    }

    var canChoosePalette: Bool {
        canChangeEditorMode
    }

    func openPalette() {
        guard canChangeEditorMode else { return }
        choosePointerTool(.paint)
    }

    func choosePalette(_ identifier: String, kind: IndividualKind, closeBlockControls: Bool = false) {
        guard canChoosePalette, kind != .player, let editing else { return }
        let tab: ScenePaletteTab = kind == .block ? .blocks : kind == .item ? .items : .init(entity: identifier)
        guard beginPaintPlacement(tab) else { return }
        entityTransform.reset()
        let version = editing.structure?.clipboard.dataVersion ?? editing.worldDataVersion ?? MinecraftTarget.dataVersion
        let navigation = workspaceRevision
        let controlsRevision = closeBlockControls && toolControlsShown ? toolControlsVisibilityRevision : nil
        let materials = editing.exportMaterials
        palettePlacement.start { [self] ticket in
            do {
                let template = try await editing.files.run {
                    try IndividualTemplate.create(
                        kind: kind, identifier: identifier, dataVersion: version, catalog: materials?.blockCatalog)
                }
                guard palettePlacement.accepts(ticket), self.editing === editing, workspaceRevision == navigation, canChoosePalette, paintCatalogShown,
                    paletteTab == tab, editing.exportMaterials?.identity == materials?.identity
                else { return }
                if kind == .block {
                    editing.chooseMaterial(identifier)
                    if controlsRevision == toolControlsVisibilityRevision { toolControlsShown = false }
                } else {
                    let value = try await editing.files.run { try template.clipboard(catalog: materials?.blockCatalog) }
                    guard palettePlacement.accepts(ticket), self.editing === editing, workspaceRevision == navigation, canChoosePalette, paintCatalogShown,
                        paletteTab == tab, editing.exportMaterials?.identity == materials?.identity
                    else { return }
                    try editing.placeIndividual(value, stamping: true)
                    startSelecting()
                }
            } catch is CancellationError {} catch {
                if palettePlacement.accepts(ticket), self.editing === editing, workspaceRevision == navigation, canChoosePalette, paintCatalogShown,
                    paletteTab == tab, editing.exportMaterials?.identity == materials?.identity
                {
                    editing.fail(error)
                }
            }
        }
    }
}
