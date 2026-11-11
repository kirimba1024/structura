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
    package static let documentAcceptance = "Apply accepts these items in memory. Save writes the document."
    @Binding package var text: String
    package let dataVersion: Int
    package var key = "Items"
    package var player = false
    package var materials: MaterialLibrary?
    package var acceptance = InventoryGridPanel.documentAcceptance
    package var path: [NBTPath.Component] = []
    package var copyBaseline: @MainActor () async throws -> NBT? = { nil }
    package var copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil
    package var input: InventoryInputSession? = nil
    package var properties: NBTPropertiesInputSession? = nil
    package var tree: NBTTreeInput? = nil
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
    private enum SlotAction { case item, quantity, details }
    private struct SlotRequest {
        let owner: ObjectIdentifier
        let slot: Int
        let action: SlotAction
    }
    @State private var overlay: SlotRequest?
    @State private var pendingOverlay: SlotRequest?
    @State private var browser: ResourceBrowserSession?
    @State private var quantityBaseline = "1"
    @State private var pendingIcon: CGImage?
    @State private var pendingIconID = ""
    private struct ItemIconRequest: Equatable {
        let item: String
        let materials: Data?
    }
    private struct Request: Hashable {
        let text: String
        let editor: ObjectIdentifier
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
            slotPanel
            if !problem.isEmpty { PanelNote(problem) }
            if !editor.busy, editor.hasInputChanges, !editor.message.isEmpty {
                PanelNote(editor.message).hoverHint(editor.message)
            }
        }.task(
            id: Request(
                text: text, editor: ObjectIdentifier(editor), key: key, path: path,
                player: player, equipment: entityEquipment, materials: materials?.fingerprint)
        ) { await refresh() }
        .task(id: ItemIconRequest(item: editor.item, materials: materials?.fingerprint)) { await refreshPendingIcon() }
        .onAppear { slotNumber = String(editor.selected) }
        .onChange(of: editor.selected) { _, slot in
            slotNumber = String(slot)
            if let request = pendingOverlay, request.slot == slot { present(request) }
        }
        .onChange(of: ObjectIdentifier(editor)) { _, _ in
            overlay = nil
            pendingOverlay = nil
            browser = nil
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
        VStack(alignment: .leading, spacing: 4) {
            if !playerEquipment.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                    ForEach(playerEquipment, id: \.rawValue) { slot in slotButton(slot.rawValue) }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: entityEquipment ? 4 : 2), count: entityEquipment ? 6 : 9), spacing: 2) {
                ForEach(slots.filter { slot in !playerEquipment.contains { $0.rawValue == slot } }, id: \.self) { slot in slotButton(slot) }
            }
        }
    }

    private var slotDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ResourcePicker(identifier: Binding(get: { editor.item }, set: { editor.item = $0 }), materials: materials)
                IconActionButton(
                    "checkmark", title: "Update item", detail: "Validate the item ID and quantity in this inventory draft.",
                    disabledReason: editor.item.isEmpty ? "Choose an item first" : nil
                ) { acceptInput() }
                IconActionButton(
                    "trash", title: "Remove item", detail: "Remove this stack from the inventory draft. " + acceptance,
                    disabledReason: entries[editor.selected] == nil && !editor.hasInputChanges ? "This slot is empty" : nil
                ) {
                    update(0)
                    overlay = nil
                }
                if copyItem != nil {
                    IconActionButton(
                        "square.and.pencil", title: "Edit item copy",
                        detail: "Edit an independent copy's properties, quantity and NBT. The original slot stays unchanged.",
                        disabledReason: entries[editor.selected] == nil ? "Choose a stored item to copy" : nil
                    ) {
                        copySelectedItem()
                        overlay = nil
                    }
                }
            }.disabled(reason: editor.busy ? "Wait for the current inventory update to finish" : nil)
            if !entityEquipment { otherSlot }
            if let properties, let path = itemPaths[editor.selected] {
                NBTPropertiesPanel(text: $text, input: properties, dataVersion: dataVersion, focusPath: path).frame(minHeight: 120, maxHeight: 280)
            }
            if let path = itemPaths[editor.selected] {
                Section("NBT") {
                    NBTTreePanel(text: $text, expanded: true, showsHeader: false, paths: [path], worker: Self.worker, input: tree).id(path)
                }
            }
            if !note.isEmpty { PanelNote(note) }
        }.padding(8).frame(width: 320).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private var otherSlot: some View {
        HStack(spacing: 4) {
            TextField("−128…127", text: $slotNumber).modifier(PixelTextFieldAppearance()).frame(width: 88).onSubmit { selectSlotNumber() }
            IconActionButton(
                "scope", title: "Select slot", detail: "Select the entered slot number. Pending input remains with its current slot until validated.",
                disabledReason: slotUnavailable
            ) { selectSlotNumber() }
        }
    }

    private var playerEquipment: [PlayerEquipmentSlot] { player && key == "Inventory" && !equipmentIsSeparate ? PlayerEquipmentSlot.allCases : [] }
    private var note: String {
        if !problem.isEmpty { return problem }
        return editor.message
    }
    private var slotUnavailable: String? {
        if editor.busy { return "Wait for the current inventory update to finish" }
        return ready ? nil : "Wait for the inventory to load"
    }
    private func slotName(_ slot: Int) -> String {
        entityEquipment ? EntityEquipmentSlot(rawValue: slot)?.label ?? "Slot \(slot)" : playerEquipment.first { $0.rawValue == slot }?.label ?? "Slot \(slot)"
    }

    private func slotHelp(_ slot: Int) -> String {
        let id = shownItem(slot)
        let name = id.map { $0.hasPrefix("minecraft:") ? ObjectNames.display($0) : $0 } ?? "Empty"
        let title = slotName(slot) + ": " + name + (slot == editor.selected && editor.hasInputChanges ? " · Pending changes" : "")
        return [
            title, "Click to choose an item. Click its number to change quantity; right-click for item data and removal.", slot == editor.selected ? note : "",
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private var pendingAmount: Int? { Int(editor.countText.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private func shownItem(_ slot: Int) -> String? {
        if slot == editor.selected, editor.hasInputChanges {
            guard !editor.item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                pendingAmount != 0 || overlay?.action == .quantity && overlay?.slot == slot
            else { return nil }
            return ResourceIdentifier(editor.item).identifier
        }
        return entries[slot]?["id"]?.text
    }

    private func slotButton(_ slot: Int) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                select(slot, action: .item)
            } label: {
                Group {
                    if let name = shownItem(slot) {
                        if let icon = icons[name] ?? (slot == editor.selected && pendingIconID == name ? pendingIcon : nil) {
                            PixelArtImage(icon).padding(2)
                        } else {
                            ActionIcon("shippingbox").font(.system(size: 16)).foregroundStyle(Appearance.secondaryInk)
                        }
                    } else {
                        Text("+").font(.system(size: 11)).foregroundStyle(Appearance.secondaryInk)
                    }
                }.frame(height: 30).frame(maxWidth: .infinity).background(Appearance.input)
                    .border(editor.selected == slot ? Appearance.accent : Appearance.muted, width: editor.selected == slot ? 2 : 1).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverHint(slotHelp(slot)).accessibilityLabel(slotHelp(slot))
            if shownItem(slot) != nil {
                let amount = slot == editor.selected && editor.hasInputChanges ? pendingAmount : ItemStackSchema.countTag(in: entries[slot])?.integer
                InventoryStackCount(
                    value: Binding(
                        get: { slot == editor.selected ? editor.countText : amount.map(String.init) ?? "?" },
                        set: { value in
                            guard overlay?.owner == ObjectIdentifier(editor), overlay?.slot == slot, editor.selected == slot else { return }
                            editor.countText = value
                        }), editing: overlay?.owner == ObjectIdentifier(editor) && overlay?.slot == slot && overlay?.action == .quantity,
                    begin: { select(slot, action: .quantity) }, accept: { dismissOverlay(acceptQuantity: true) },
                    cancel: {
                        if overlay?.owner == ObjectIdentifier(editor), editor.selected == slot { editor.countText = quantityBaseline }
                        dismissOverlay(acceptQuantity: false)
                    }
                ).padding(1)
                    .hoverHint(
                        "Change quantity · " + slotName(slot)
                            + "\n0…\(ItemStackSchema(dataVersion: dataVersion).maximumCount). Enter or click outside to accept; Esc cancels."
                    )
                    .accessibilityLabel("Change quantity · " + slotName(slot))
            }
        }.overlay(alignment: .topLeading) {
            if slot == editor.selected, editor.hasInputChanges {
                Image(systemName: editor.message.isEmpty ? "circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 7)).foregroundStyle(
                    Appearance.accent
                ).padding(2).allowsHitTesting(false)
            }
        }.contextMenu {
            Button("Choose item…") { select(slot, action: .item) }
            if shownItem(slot) != nil { Button("Change quantity…") { select(slot, action: .quantity) } }
            Button("Item data…") { select(slot, action: .details) }
        }.hintPopover(isPresented: overlayShown(for: slot), arrowEdge: .leading) {
            if let request = overlay {
                switch request.action {
                case .item:
                    if let browser {
                        ResourceBrowser(browser: browser, selected: ResourceIdentifier(editor.item).identifier) { entry in
                            guard request.owner == ObjectIdentifier(editor), editor.selected == slot else { return }
                            editor.item = entry.identifier
                            if pendingAmount == 0 { editor.countText = "1" }
                            acceptInput()
                            dismissOverlay(acceptQuantity: false)
                        }
                    }
                case .quantity: EmptyView()
                case .details: slotDetails
                }
            }
        }.disabled(reason: slotUnavailable)
    }

    private func overlayShown(for slot: Int) -> Binding<Bool> {
        Binding(
            get: { overlay?.owner == ObjectIdentifier(editor) && overlay?.slot == slot && overlay?.action != .quantity },
            set: { if !$0 { dismissOverlay(acceptQuantity: true) } })
    }

    private func present(_ request: SlotRequest) {
        guard request.owner == ObjectIdentifier(editor), editor.selected == request.slot, !editor.busy else {
            pendingOverlay = nil
            return
        }
        if request.action == .item { browser = ResourceBrowserSession(materials: materials, kind: "item") }
        if request.action == .quantity { quantityBaseline = editor.countText }
        overlay = request
        pendingOverlay = nil
    }

    private func dismissOverlay(acceptQuantity: Bool) {
        guard acceptQuantity, let request = overlay, request.action == .quantity,
            request.owner == ObjectIdentifier(editor), request.slot == editor.selected
        else {
            overlay = nil
            browser = nil
            return
        }
        guard ready else { return }
        let input = editor.input
        acceptingProperties {
            guard overlay?.owner == request.owner, overlay?.slot == request.slot,
                request.owner == ObjectIdentifier(editor), editor.input == input
            else { return }
            editor.acceptInput(source: text, key: key, path: path, dataVersion: dataVersion, acceptance: acceptance, current: { text }, accept: { text = $0 })
            guard !editor.hasInputChanges || editor.message.isEmpty else { return }
            overlay = nil
            browser = nil
        }
    }

    private func update(_ amount: Int) {
        guard ready else { return }
        acceptingProperties {
            editor.update(
                amount, source: text, key: key, path: path, dataVersion: dataVersion, acceptance: acceptance,
                current: { text }, accept: { text = $0 })
        }
    }

    private func selectSlotNumber() {
        guard ready else { return }
        select(Int(slotNumber.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    private func select(_ slot: Int?, action: SlotAction? = nil) {
        let request = slot.flatMap { slot in action.map { SlotRequest(owner: ObjectIdentifier(editor), slot: slot, action: $0) } }
        pendingOverlay = request
        acceptingProperties {
            editor.select(
                slot, entries: entries, source: text, key: key, path: path, dataVersion: dataVersion, acceptance: acceptance, current: { text },
                accept: { text = $0 })
            guard !editor.hasInputChanges || editor.message.isEmpty else {
                pendingOverlay = nil
                return
            }
            if overlay?.action == .quantity { overlay = nil }
            if let request, editor.selected == slot { present(request) }
        }
    }

    private func acceptInput() {
        guard ready else { return }
        acceptingProperties {
            editor.acceptInput(source: text, key: key, path: path, dataVersion: dataVersion, acceptance: acceptance, current: { text }, accept: { text = $0 })
        }
    }

    private func copySelectedItem() {
        guard ready, let copyItem else { return }
        acceptingProperties {
            editor.copyItem(
                source: text, key: key, path: path, dataVersion: dataVersion, baseline: copyBaseline,
                current: { text }, updateSource: { text = $0 }, accept: copyItem)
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
                pendingOverlay = nil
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
        let source = text
        let key = key
        let player = player
        let materials = materials
        let path = NBTPath(components: path)
        let entityEquipment = entityEquipment
        let dataVersion = dataVersion
        let cachedNames = iconFingerprint == materials?.fingerprint ? Set(icons.keys) : []
        do {
            let result = try await Self.worker.runCancellable { check in
                let document = try SNBT.decode(source, check: check)
                guard let root = path.value(in: document) else { throw WorldError.invalid("This inventory no longer exists") }
                let values = try entityEquipment ? EntityEquipmentEditing.items(root, dataVersion: dataVersion) : InventoryEditing.items(root, key: key)
                let entries = Dictionary(uniqueKeysWithValues: values.map { ($0["Slot"]!.integer!, $0) })
                let slots = try entityEquipment ? EntityEquipmentSlot.allCases.map(\.rawValue) : InventoryEditing.visibleSlots(root, key: key, player: player)
                var images: [String: RasterImage] = [:]
                if let materials {
                    for name in Set(values.compactMap { $0["id"]?.text }).subtracting(cachedNames) {
                        try check()
                        if let image = try? InventoryItemIcon.image(name, materials: materials) { images[name] = image }
                    }
                }
                let paths = Dictionary(
                    uniqueKeysWithValues: values.enumerated().compactMap { offset, item -> (Int, [NBTPath.Component])? in
                        let slot = item["Slot"]!.integer!
                        if entityEquipment {
                            guard let value = EntityEquipmentSlot(rawValue: slot),
                                let suffix = EntityEquipmentEditing.path(for: value, in: root, dataVersion: dataVersion)
                            else { return nil }
                            return (slot, path.components + suffix)
                        }
                        return (slot, path.components + [.key(key), .index(offset)])
                    })
                return (
                    entries, slots, images, root["LootTable"]?.text != nil, paths, root["equipment"] != nil,
                    try InventoryOwner(root: document, path: path.components)
                )
            }
            guard !Task.isCancelled, text == source else { return }
            entries = result.0
            slots = result.1
            loot = result.3
            itemPaths = result.4
            equipmentIsSeparate = result.5
            ready = true
            problem = ""
            if iconFingerprint != materials?.fingerprint || icons.count > 256 { icons = [:] }
            iconFingerprint = materials?.fingerprint
            for (name, value) in result.2 { icons[name] = PixelImage.rgba(Data(value.pixels), width: value.width, height: value.height) }
            editor.reconcile(entries: entries, owner: result.6)
        } catch is CancellationError {} catch { if !Task.isCancelled, text == source { problem = error.localizedDescription } }
    }
    package init(
        text: Binding<String>, dataVersion: Int, key: String = "Items", player: Bool = false, materials: MaterialLibrary? = nil,
        acceptance: String = InventoryGridPanel.documentAcceptance, path: [NBTPath.Component] = [],
        copyBaseline: @escaping @MainActor () async throws -> NBT? = { nil }, copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil,
        input: InventoryInputSession? = nil, entityEquipment: Bool = false, properties: NBTPropertiesInputSession? = nil, tree: NBTTreeInput? = nil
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
        self.tree = tree
        self.entityEquipment = entityEquipment
        _localEditor = State(initialValue: InventorySlotSession(worker: Self.worker, equipment: entityEquipment))
    }
}

package struct InventoryStackCount: View {
    @Binding package var value: String
    package let editing: Bool
    package let begin: () -> Void
    package let accept: () -> Void
    package let cancel: () -> Void
    @FocusState private var focused: Bool

    package var body: some View {
        Group {
            if editing {
                TextField("", text: $value).textFieldStyle(.plain).lineLimit(1).fixedSize(horizontal: false, vertical: true)
                    .frame(width: 28, height: 16).focused($focused).onSubmit(accept)
                    .onAppear { focused = true }.onChange(of: focused) { _, value in if !value && editing { accept() } }
                    .onExitCommand(perform: cancel)
            } else {
                Button(action: begin) { Text(Int(value).map(String.init) ?? "?").frame(minWidth: 16, minHeight: 16).contentShape(Rectangle()) }.buttonStyle(
                    .plain)
            }
        }.font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white)
            .shadow(color: .black.opacity(0.9), radius: 0, x: 1, y: 1)
    }

    package init(value: Binding<String>, editing: Bool, begin: @escaping () -> Void, accept: @escaping () -> Void, cancel: @escaping () -> Void) {
        self._value = value
        self.editing = editing
        self.begin = begin
        self.accept = accept
        self.cancel = cancel
    }
}
