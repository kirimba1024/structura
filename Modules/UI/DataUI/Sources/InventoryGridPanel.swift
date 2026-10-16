import Assets
import DataEditing
import Document
import Formats
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

package struct InventoryGridPanel: View {
    @Binding package var text: String
    package let dataVersion: Int
    package var key = "Items"
    package var player = false
    package var materials: MaterialLibrary?
    package var acceptance = "Preview NBT, then Apply to accept."
    package var path: [NBTPath.Component] = []
    package var copyBaseline: @MainActor () async throws -> NBT? = { nil }
    package var copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil
    package var input: InventoryInputSession? = nil
    package var properties: NBTPropertiesInputSession? = nil
    package var catalogHeight: CGFloat? = nil
    package let entityEquipment: Bool
    @State private var entries: [Int: NBT] = [:]
    @State private var slots = Array(0..<27)
    @State private var localEditor = InventorySlotSession(worker: Self.worker)
    private var editor: InventorySlotSession { input?.editor(key: key, path: path, dataVersion: dataVersion, equipment: entityEquipment) ?? localEditor }
    @State private var problem = ""
    @State private var icons: [String: CGImage] = [:]
    @State private var iconFingerprint: Data?
    @State private var loot = false
    @State private var ready = false
    @State private var equipmentIsSeparate = false
    @State private var itemPaths: [Int: [NBTPath.Component]] = [:]
    @State private var slotNumber = "0"
    @State private var choosingItem: ObjectIdentifier?
    @State private var browseAfterSelection: BrowseRequest?
    private struct BrowseRequest {
        let owner: ObjectIdentifier
        let slot: Int
    }
    @State private var pendingIcon: CGImage?
    @State private var pendingIconID = ""
    @State private var catalog: ResourceBrowserSession?
    private struct ItemIconRequest: Equatable {
        let item: String
        let materials: Data?
    }
    private struct Request: Hashable {
        let text: String
        let key: String
        let path: [NBTPath.Component]
        let player: Bool
        let equipment: Bool
        let materials: Data?
    }
    private static let worker = InventoryInputSession.worker

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if loot { PanelNote("Loot has not been generated in this container. The stored slots below are empty until Minecraft opens it.") }
            if let catalogHeight {
                HStack(alignment: .top, spacing: 12) {
                    ScrollView { slotPanel }.frame(width: Appearance.panelWidth - 16)
                    ScrollView { itemPanel }.frame(width: 280)
                    if let catalog {
                        ResourceBrowser(browser: catalog, selected: ResourceIdentifier(editor.item).identifier, embedded: true) { entry in
                            guard ready else { return }
                            editor.item = entry.id
                        }.disabled(!ready)
                    }
                }.frame(height: catalogHeight)
                    .task(id: materials?.fingerprint) { catalog = ResourceBrowserSession(materials: materials, kind: "item") }
            } else {
                InventoryColumns {
                    slotPanel
                    itemPanel
                }
            }
        }.task(id: Request(text: text, key: key, path: path, player: player, equipment: entityEquipment, materials: materials?.fingerprint)) { await refresh() }
            .task(id: ItemIconRequest(item: editor.item, materials: materials?.fingerprint)) { await refreshPendingIcon() }
            .onAppear { slotNumber = String(editor.selected) }
            .onChange(of: editor.selected) { _, slot in
                slotNumber = String(slot)
                if let request = browseAfterSelection, request.owner == ObjectIdentifier(editor), request.slot == slot { choosingItem = request.owner }
                browseAfterSelection = nil
            }
            .onChange(of: ObjectIdentifier(editor)) { _, _ in
                choosingItem = nil
                browseAfterSelection = nil
            }
            .onChange(of: catalogHeight == nil) { _, usesPopover in
                if !usesPopover { choosingItem = nil; browseAfterSelection = nil }
            }
            .onDisappear { editor.cancel() }
            .onChange(of: key) { _, _ in
                input?.cancel()
                localEditor.cancel()
            }
            .onChange(of: path) { _, _ in
                input?.cancel()
                localEditor.cancel()
            }
    }

    private var slotPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !playerEquipment.isEmpty {
                Text("Equipment · Inventory slots").font(Appearance.note)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                    ForEach(playerEquipment, id: \.rawValue) { slot in
                        VStack(spacing: 4) {
                            Text(slot.label).font(.system(size: 11)).lineLimit(1)
                            slotButton(slot.rawValue)
                        }
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: entityEquipment ? 4 : 2), count: entityEquipment ? 6 : 9), spacing: 2) {
                ForEach(slots.filter { slot in !playerEquipment.contains { $0.rawValue == slot } }, id: \.self) { slot in
                    if entityEquipment {
                        VStack(spacing: 4) {
                            Text(EntityEquipmentSlot(rawValue: slot)?.shortLabel ?? "").font(.system(size: 11)).lineLimit(1)
                            slotButton(slot)
                        }
                    } else {
                        slotButton(slot)
                    }
                }
            }
            if !entityEquipment, catalogHeight != nil { otherSlot }
        }
    }

    private var itemPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if catalogHeight != nil {
                HStack(spacing: 8) {
                    Text(slotName(editor.selected) + ":").foregroundStyle(Appearance.muted)
                    if let pendingIcon, pendingIconID == ResourceIdentifier(editor.item).identifier {
                        Image(decorative: pendingIcon, scale: 1).resizable().interpolation(.none).frame(width: 24, height: 24)
                    }
                    Text(editor.item.isEmpty ? "Choose an item →" : editor.item.hasPrefix("minecraft:") ? ObjectNames.display(editor.item) : editor.item)
                        .font(Appearance.note).lineLimit(1).help(editor.item)
                }.font(Appearance.note).frame(height: 28)
            }
            ResourcePicker(
                identifier: Binding(get: { editor.item }, set: { editor.item = $0 }), materials: materials, catalogFirst: true, browsing: browsingItem,
                showsBrowseButton: catalogHeight == nil, labelPrefix: slotName(editor.selected)
            ).id(ObjectIdentifier(editor)).disabled(!ready)
            HStack(spacing: 4) {
                Text("Quantity").font(Appearance.note)
                TextField("Count", text: Binding(get: { editor.countText }, set: { editor.countText = $0 })).modifier(PixelTextFieldAppearance()).frame(
                    width: 60
                ).onSubmit { acceptInput() }
                ForEach([1, 16, 64], id: \.self) { amount in
                    Button(String(amount)) { editor.count = amount }.help("Set quantity to \(amount)")
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(!ready)
            HStack(spacing: 4) {
                Button(entries[editor.selected] == nil ? "Add item" : "Update item") { acceptInput() }
                    .disabled(editor.busy || !ready || editor.item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Remove") { update(0) }.disabled(editor.busy || !ready || entries[editor.selected] == nil && !editor.hasInputChanges)
                if copyItem != nil {
                    Menu {
                        Button("Edit item copy") { copySelectedItem() }.disabled(editor.busy || !ready || entries[editor.selected] == nil)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton).frame(width: 28)
                    .help("More item actions").accessibilityLabel("More item actions")
                }
                PanelHelp(
                    acceptance + " Switching sections keeps your input." + (copyItem == nil ? "" : " Edit item copy opens a separate copy in Individual."))
            }.buttonStyle(PixelButtonStyle(expands: true))
            if !note.isEmpty { PanelNote(note).frame(maxWidth: .infinity, alignment: .leading) }
            if let properties, let path = itemPaths[editor.selected] {
                DisclosureGroup("Item properties") {
                    NBTPropertiesPanel(text: $text, input: properties, dataVersion: dataVersion, focusPath: path).frame(minHeight: 180, maxHeight: 360)
                }
            }
            DisclosureGroup("Advanced item data") {
                if let path = itemPaths[editor.selected] {
                    NBTTreePanel(text: $text, expanded: true, paths: [path], worker: Self.worker).id(path)
                } else {
                    PanelNote("Select an occupied slot to inspect its components and NBT.")
                }
            }
            if !entityEquipment, catalogHeight == nil { otherSlot }
        }
    }

    private var otherSlot: some View {
        DisclosureGroup("Other slot…") {
            HStack(spacing: 4) {
                Text("Slot").font(Appearance.note)
                TextField("−128…127", text: $slotNumber).modifier(PixelTextFieldAppearance()).frame(width: 88).onSubmit { selectSlotNumber() }
                Button("Select slot") { selectSlotNumber() }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editor.busy || !ready)
            }
        }
    }

    private var playerEquipment: [PlayerEquipmentSlot] { player && key == "Inventory" && !equipmentIsSeparate ? PlayerEquipmentSlot.allCases : [] }
    private var note: String {
        if !problem.isEmpty { return problem }
        return editor.message
    }
    private func slotName(_ slot: Int) -> String {
        entityEquipment ? EntityEquipmentSlot(rawValue: slot)?.label ?? "Slot \(slot)" : playerEquipment.first { $0.rawValue == slot }?.label ?? "Slot \(slot)"
    }

    private func slotHelp(_ slot: Int) -> String {
        let id = shownItem(slot)
        let name = id.map { $0.hasPrefix("minecraft:") ? ObjectNames.display($0) : $0 } ?? "Empty"
        return slotName(slot) + ": " + name + (slot == editor.selected && editor.hasInputChanges ? " · Pending changes" : "")
    }

    private var pendingAmount: Int? { Int(editor.countText.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var browsingItem: Binding<Bool> {
        let owner = ObjectIdentifier(editor)
        return Binding(get: { choosingItem == owner }, set: { choosingItem = $0 ? owner : nil })
    }

    private func shownItem(_ slot: Int) -> String? {
        if slot == editor.selected, editor.hasInputChanges {
            guard !editor.item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, pendingAmount != 0 else { return nil }
            return ResourceIdentifier(editor.item).identifier
        }
        return entries[slot]?["id"]?.text
    }

    private func slotButton(_ slot: Int) -> some View {
        Button {
            guard ready else { return }
            select(slot, browse: catalogHeight == nil && entries[slot] == nil)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                if let name = shownItem(slot) {
                    if let icon = icons[name] ?? (slot == editor.selected && pendingIconID == name ? pendingIcon : nil) {
                        Image(decorative: icon, scale: 1).resizable().interpolation(.none).scaledToFit().padding(2)
                    } else {
                        Text(String(ObjectNames.display(name).prefix(2))).font(Appearance.note).frame(
                            maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    }
                    let amount = slot == editor.selected && editor.hasInputChanges ? pendingAmount : ItemStackSchema.countTag(in: entries[slot])?.integer
                    Text(amount.map(String.init) ?? "?").font(.system(size: 10, weight: .bold, design: .monospaced)).padding(1).background(
                        Appearance.paper.opacity(0.85))
                } else {
                    Text(entityEquipment || playerEquipment.contains { $0.rawValue == slot } ? "Empty" : "+").font(.system(size: 11)).foregroundStyle(
                        Appearance.muted
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }.frame(height: 30).frame(maxWidth: .infinity).background(Appearance.input)
                .border(editor.selected == slot ? Appearance.accent : Appearance.muted, width: editor.selected == slot ? 2 : 1).contentShape(Rectangle())
                .overlay(alignment: .topLeading) {
                    if slot == editor.selected, editor.hasInputChanges { Text("•").foregroundStyle(Appearance.accent).font(.system(size: 10)).padding(1) }
                }
        }.buttonStyle(.plain).help(slotHelp(slot)).accessibilityLabel(slotHelp(slot)).disabled(editor.busy || !ready)
    }

    private func update(_ amount: Int) {
        guard ready else { return }
        acceptingProperties {
            editor.update(amount,source: text,key: key,path: path,dataVersion: dataVersion,acceptance: acceptance,
                          current: { text },accept: { text = $0 })
        }
    }

    private func selectSlotNumber() {
        guard ready else { return }
        select(Int(slotNumber.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    private func select(_ slot: Int?, browse: Bool = false) {
        let owner = ObjectIdentifier(editor)
        browseAfterSelection = browse ? slot.map { BrowseRequest(owner: owner, slot: $0) } : nil
        acceptingProperties {
            editor.select(
                slot, entries: entries, source: text, key: key, path: path, dataVersion: dataVersion, acceptance: acceptance, current: { text },
                accept: { text = $0 })
            if editor.selected == slot {
                if browse { choosingItem = owner }
                browseAfterSelection = nil
            }
        }
    }

    private func acceptInput() {
        guard ready else { return }
        acceptingProperties { editor.acceptInput(source: text,key: key,path: path,dataVersion: dataVersion,acceptance: acceptance,current: { text },accept: { text = $0 }) }
    }

    private func copySelectedItem() {
        guard ready,let copyItem else { return }
        acceptingProperties {
            editor.copyItem(source: text,key: key,path: path,dataVersion: dataVersion,baseline: copyBaseline,
                            current: { text },updateSource: { text = $0 },accept: copyItem)
        }
    }

    private func acceptingProperties(_ action: @escaping @MainActor () -> Void) {
        guard let properties, properties.hasChanges else {
            action()
            return
        }
        Task {
            do {
                try await properties.acceptAll(current: { text }, accept: { text = $0 })
                action()
            } catch {
                browseAfterSelection = nil
                problem = error.localizedDescription
            }
        }
    }

    private func refreshPendingIcon() async {
        pendingIcon = nil
        let item = editor.item
        let materials = materials
        guard !item.isEmpty, let materials else { return }
        do {
            let icon = try await Self.worker.runCancellable { check in
                try check()
                return try InventoryItemIcon.image(ResourceIdentifier(item).identifier, materials: materials)
            }
            guard !Task.isCancelled, editor.item == item, let icon else { return }
            pendingIconID = ResourceIdentifier(item).identifier
            pendingIcon = PixelImage.rgba(Data(icon.pixels), width: icon.width, height: icon.height)
        } catch {}
    }

    private func refresh() async {
        ready = false
        let source = text,key = key,player = player,materials = materials,path = NBTPath(components: path),entityEquipment = entityEquipment,dataVersion = dataVersion
        let cachedNames = iconFingerprint == materials?.fingerprint ? Set(icons.keys) : []
        do {
            let result = try await Self.worker.runCancellable { check in
                let document = try SNBT.decode(source,check: check)
                guard let root = path.value(in: document) else { throw WorldError.invalid("This inventory no longer exists") }
                let values = try entityEquipment ? EntityEquipmentEditing.items(root,dataVersion: dataVersion) : InventoryEditing.items(root,key: key)
                let entries = Dictionary(uniqueKeysWithValues: values.map { ($0["Slot"]!.integer!,$0) })
                let slots = try entityEquipment ? EntityEquipmentSlot.allCases.map(\.rawValue) : InventoryEditing.visibleSlots(root,key: key,player: player)
                var images: [String: RasterImage] = [:]
                if let materials {
                    for name in Set(values.compactMap { $0["id"]?.text }).subtracting(cachedNames) {
                        try check()
                        if let image = try? InventoryItemIcon.image(name,materials: materials) { images[name] = image }
                    }
                }
                let paths = Dictionary(uniqueKeysWithValues: values.enumerated().compactMap { offset,item -> (Int,[NBTPath.Component])? in
                    let slot = item["Slot"]!.integer!
                    if entityEquipment {
                        guard let value = EntityEquipmentSlot(rawValue: slot),let suffix = EntityEquipmentEditing.path(for: value,in: root,dataVersion: dataVersion) else { return nil }
                        return (slot,path.components+suffix)
                    }
                    return (slot,path.components+[.key(key),.index(offset)])
                })
                return (entries,slots,images,root["LootTable"]?.text != nil,paths,root["equipment"] != nil)
            }
            guard !Task.isCancelled,text == source else { return }
            entries = result.0; slots = result.1; loot = result.3; itemPaths = result.4
            equipmentIsSeparate = result.5
            ready = true; problem = ""
            if iconFingerprint != materials?.fingerprint || icons.count > 256 { icons = [:] }
            iconFingerprint = materials?.fingerprint
            for (name,value) in result.2 { icons[name] = PixelImage.rgba(Data(value.pixels),width: value.width,height: value.height) }
            editor.reconcile(entries: entries)
        } catch is CancellationError {}
        catch { if !Task.isCancelled,text == source { problem = error.localizedDescription } }
    }
    package init(
        text: Binding<String>, dataVersion: Int, key: String = "Items", player: Bool = false, materials: MaterialLibrary? = nil,
        acceptance: String = "Preview NBT, then Apply to accept.", path: [NBTPath.Component] = [],
        copyBaseline: @escaping @MainActor () async throws -> NBT? = { nil }, copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil,
        input: InventoryInputSession? = nil, entityEquipment: Bool = false, properties: NBTPropertiesInputSession? = nil, catalogHeight: CGFloat? = nil
    ) {
        self._text = text
        self.dataVersion = dataVersion
        self.key = key
        self.player = player
        self.materials = materials
        self.acceptance = acceptance
        self.path = path
        self.copyBaseline = copyBaseline
        self.copyItem = copyItem
        self.input = input
        self.properties = properties
        self.catalogHeight = catalogHeight
        self.entityEquipment = entityEquipment
        _localEditor = State(initialValue: InventorySlotSession(worker: Self.worker,equipment: entityEquipment))
    }
}

private struct InventoryColumns: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? Appearance.panelWidth - 16
        let width = proposed.isFinite ? max(0, proposed) : Appearance.panelWidth - 16
        return CGSize(width: width, height: frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard subviews.count == 2 else { return [] }
        let wide = width >= 640
        let gridWidth = wide ? Appearance.panelWidth - 16 : width
        let itemWidth = wide ? width - gridWidth - 12 : width
        let gridSize = subviews[0].sizeThatFits(ProposedViewSize(width: gridWidth, height: nil))
        let itemSize = subviews[1].sizeThatFits(ProposedViewSize(width: itemWidth, height: nil))
        return [
            CGRect(origin: .zero, size: CGSize(width: gridWidth, height: gridSize.height)),
            CGRect(origin: CGPoint(x: wide ? gridWidth + 12 : 0, y: wide ? 0 : gridSize.height + 8), size: CGSize(width: itemWidth, height: itemSize.height)),
        ]
    }
}
