import Analysis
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
    package let gameVersion: Int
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
    package var sharedRoots: NBTRootSession? = nil
    package let entityEquipment: Bool
    @State private var grid: InventoryGridData?
    private var entries: [Int: NBT] { grid?.entries ?? [:] }
    @State private var localEditor = InventorySlotSession(worker: Self.worker)
    private var editor: InventorySlotSession {
        input?.editor(key: key, path: path, dataVersion: dataVersion, equipment: entityEquipment, gameVersion: gameVersion) ?? localEditor
    }
    @State private var problem = ""
    @State private var images = InventoryImages()
    @State private var localRoots = NBTRootSession()
    private var roots: NBTRootSession { sharedRoots ?? input?.roots ?? tree?.roots ?? localRoots }
    @State private var ready = false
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
    @State private var detailsShown = false
    private struct Request: Hashable {
        let text: NBTString
        let editor: ObjectIdentifier
        let key: String
        let path: [NBTPath.Component]
        let player: Bool
        let equipment: Bool
        let dataVersion: Int
        let gameVersion: Int
        let owner: ObjectIdentifier
    }
    private struct ImagesRequest: Hashable {
        let names: [String]
        let materials: Data?
    }
    private static let worker = InventoryInputSession.worker

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let grid {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        slotPanel.frame(width: 286)
                        slotControls.frame(width: 224)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        slotPanel
                        slotControls
                    }
                }
                if grid.loot { PanelNote("Editing a slot replaces generated loot with stored items. Undo restores the loot table.") }
                if grid.capacity == 0 { PanelNote("This animal has no cargo slots.") }
                if detailsShown { slotDetails }
            } else if problem.isEmpty {
                PanelNote("Reading inventory…")
            }
            if !problem.isEmpty { PanelNote(problem) }
            if !editor.message.isEmpty {
                PanelNote(editor.message).hoverHint(editor.message)
            }
        }.task(
            id: Request(
                text: NBTString(text), editor: ObjectIdentifier(editor), key: key, path: path,
                player: player, equipment: entityEquipment, dataVersion: dataVersion, gameVersion: gameVersion, owner: ObjectIdentifier(roots))
        ) { await refresh() }
        .task(id: ImagesRequest(names: entries.values.compactMap { $0["id"]?.text }.sorted(), materials: materials?.fingerprint)) {
            await images.refresh(entries.values.compactMap { $0["id"]?.text }, materials: materials)
        }
        .onAppear { slotNumber = String(editor.selected) }
        .onChange(of: editor.selected) { _, slot in
            slotNumber = String(slot)
            if let request = pendingOverlay, request.slot == slot {
                present(request)
            } else if overlay?.slot != slot {
                dismissOverlay(acceptQuantity: false)
            }
        }
        .onChange(of: ObjectIdentifier(editor)) { _, _ in
            grid = nil
            ready = false
            overlay = nil
            pendingOverlay = nil
            browser = nil
            detailsShown = false
        }
        .onDisappear { if input == nil { localEditor.cancel() } }
        .onChange(of: key) { _, _ in
            grid = nil
            ready = false
            if !player { input?.cancel() }
            localEditor.cancel()
        }
        .onChange(of: path) { _, _ in
            grid = nil
            ready = false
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
                ForEach((grid?.slots ?? []).filter { slot in !playerEquipment.contains { $0.rawValue == slot } }, id: \.self) { slot in slotButton(slot) }
            }
        }
    }

    private var slotControls: some View {
        let owner = editor
        let slot = owner.selected
        return VStack(alignment: .leading, spacing: 8) {
            Text(slotName(editor.selected)).font(Appearance.note)
            HStack(spacing: 4) {
                ResourcePicker(
                    identifier: Binding(
                        get: { owner.item },
                        set: {
                            guard owner.selected == slot else { return }
                            owner.item = $0
                            if pendingAmount == 0, !$0.isEmpty { owner.countText = "1" }
                        }), materials: materials
                ).id(slot).id(ObjectIdentifier(owner))
            }
            HStack(spacing: 4) {
                Text("Quantity").font(Appearance.note)
                TextField("1", text: Binding(get: { editor.countText }, set: { editor.countText = $0 }))
                    .modifier(PixelTextFieldAppearance()).frame(width: 64).onSubmit { acceptInput() }
                    .hoverHint(
                        "Quantity · 0…\(ItemStackSchema(dataVersion: dataVersion).maximumCount)\n0 removes this stack. Apply or Save accepts the current item and quantity."
                    )
                    .accessibilityLabel("Quantity")
                Text("0…\(ItemStackSchema(dataVersion: dataVersion).maximumCount)").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            }
            PixelActionGroup {
                ForEach([1, 16, 64], id: \.self) { amount in
                    Button {
                        editor.countText = String(amount)
                    } label: {
                        Text(String(amount))
                    }
                    .hoverHint("Quantity \(amount)\nSet this stack to \(amount) items. Apply or Save accepts the change.")
                }
                IconActionButton(
                    "trash", title: "Remove item", detail: "Remove this stack from the current inventory. " + acceptance,
                    disabledReason: entries[editor.selected] == nil && !editor.hasInputChanges ? "This slot is empty" : nil
                ) {
                    update(0)
                }
                if copyItem != nil {
                    IconActionButton(
                        "square.and.pencil", title: "Edit item copy",
                        detail: "Edit an independent copy's properties, quantity and NBT. The original slot stays unchanged.",
                        disabledReason: entries[editor.selected] == nil ? "Choose a stored item to copy" : nil
                    ) {
                        copySelectedItem()
                    }
                }
                IconActionButton(
                    "curlybraces", title: "Item data", detail: "Show this slot's properties, complete stored data and custom slot number below.",
                    selected: detailsShown
                ) { detailsShown.toggle() }
            }.buttonStyle(PixelButtonStyle())
        }.disabled(reason: slotUnavailable)
    }

    private var slotDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !entityEquipment { otherSlot }
            if let properties, let path = grid?.paths[editor.selected] {
                NBTPropertiesPanel(text: $text, input: properties, dataVersion: dataVersion, focusPath: path).frame(minHeight: 120, maxHeight: 280)
            }
            if let path = grid?.paths[editor.selected] {
                Section("NBT") {
                    NBTTreePanel(
                        text: $text, expanded: true, showsHeader: false, paths: [path], worker: Self.worker, input: tree,
                        properties: properties, inventory: input
                    ).id(path)
                }
            }
        }.font(Appearance.body).foregroundStyle(Appearance.ink)
    }

    private var otherSlot: some View {
        HStack(spacing: 4) {
            Text("Slot").font(Appearance.note)
            TextField("−128…127", text: $slotNumber).modifier(PixelTextFieldAppearance()).frame(width: 88).onSubmit { selectSlotNumber() }
                .accessibilityLabel("Slot number")
                .hoverHint("Slot number · −128…127\nSelect a stored or empty slot, including custom inventory slots.")
            IconActionButton(
                "scope", title: "Select slot", detail: "Select the entered slot number. Pending input remains with its current slot until validated.",
                disabledReason: slotUnavailable
            ) { selectSlotNumber() }
        }
    }

    private var playerEquipment: [PlayerEquipmentSlot] {
        player && key == "Inventory" && grid?.equipmentIsSeparate == false ? PlayerEquipmentSlot.allCases : []
    }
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
            title, "Click to select this slot. Empty slots open the item catalog; the selected item, quantity and actions are shown beside the inventory.",
            slot == editor.selected ? note : "",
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
                select(slot, action: shownItem(slot) == nil ? .item : nil)
            } label: {
                Group {
                    if let name = shownItem(slot) {
                        if let icon = images.images[name] {
                            PixelArtImage(icon).padding(2)
                        } else if slot == editor.selected, editor.hasInputChanges {
                            ResourceIcon(name, kind: "item", materials: materials, side: 26).padding(2)
                        } else if let failure = images.failures[name] {
                            CatalogThumbnail(image: nil, name: ObjectNames.display(name), kind: "item", identifier: name, problem: failure)
                                .frame(width: 26, height: 26).padding(2)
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
                            + "\n0…\(ItemStackSchema(dataVersion: dataVersion).maximumCount). Return accepts the quantity; Esc restores it."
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
                        ResourceBrowser(
                            browser: browser, selected: ResourceIdentifier(editor.item).identifier,
                            onClose: {
                                if self.browser === browser { dismissOverlay(acceptQuantity: false) }
                            }
                        ) { entry in
                            guard self.browser === browser, request.owner == ObjectIdentifier(editor), editor.selected == slot else { return }
                            editor.chooseCatalogItem(entry.identifier)
                            if pendingAmount == 0 { editor.countText = "1" }
                            acceptInput()
                            dismissOverlay(acceptQuantity: false)
                        }
                    }
                case .quantity: EmptyView()
                case .details: EmptyView()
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
        if request.action == .details {
            detailsShown = true
            overlay = nil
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
            editor.acceptInput(
                source: text, key: key, path: path, dataVersion: dataVersion, gameVersion: gameVersion, acceptance: acceptance, current: { text },
                accept: { text = $0 })
            guard !editor.hasInputChanges || editor.message.isEmpty else { return }
            overlay = nil
            browser = nil
        }
    }

    private func update(_ amount: Int) {
        guard ready else { return }
        acceptingProperties {
            editor.update(
                amount, source: text, key: key, path: path, dataVersion: dataVersion, gameVersion: gameVersion, acceptance: acceptance,
                current: { text }, accept: { text = $0 })
        }
    }

    private func selectSlotNumber() {
        guard ready else { return }
        select(Int(slotNumber.trimmingCharacters(in: .whitespacesAndNewlines)), allowCustomSlot: true)
    }

    private func select(_ slot: Int?, action: SlotAction? = nil, allowCustomSlot: Bool = false) {
        let request = slot.flatMap { slot in action.map { SlotRequest(owner: ObjectIdentifier(editor), slot: slot, action: $0) } }
        pendingOverlay = request
        acceptingProperties {
            editor.select(
                slot, entries: entries, source: text, key: key, path: path, dataVersion: dataVersion, gameVersion: gameVersion, acceptance: acceptance,
                allowCustomSlot: allowCustomSlot,
                current: { text },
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
            editor.acceptInput(
                source: text, key: key, path: path, dataVersion: dataVersion, gameVersion: gameVersion, acceptance: acceptance, current: { text },
                accept: { text = $0 })
        }
    }

    private func copySelectedItem() {
        guard ready, let copyItem else { return }
        acceptingProperties {
            editor.copyItem(
                source: text, key: key, path: path, dataVersion: dataVersion, gameVersion: gameVersion, baseline: copyBaseline,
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

    private func refresh() async {
        ready = false
        let expectedEditor = editor
        let source = text
        let key = key
        let player = player
        let path = path
        let entityEquipment = entityEquipment
        let dataVersion = dataVersion
        do {
            let document = try await roots.read(source, worker: Self.worker)
            let result = try await Self.worker.runCancellable { check in
                try InventoryGridData(
                    document: document, key: key, path: path, player: player, equipment: entityEquipment, dataVersion: dataVersion, check: check)
            }
            guard !Task.isCancelled, editor === expectedEditor, text.utf8.elementsEqual(source.utf8) else { return }
            grid = result
            ready = true
            problem = ""
            expectedEditor.reconcile(entries: result.entries, owner: result.owner, slots: result.slots)
        } catch is CancellationError {} catch { if !Task.isCancelled, text.utf8.elementsEqual(source.utf8) { problem = error.localizedDescription } }
    }
    package init(
        text: Binding<String>, dataVersion: Int, gameVersion: Int? = nil, key: String = "Items", player: Bool = false, materials: MaterialLibrary? = nil,
        acceptance: String = InventoryGridPanel.documentAcceptance, path: [NBTPath.Component] = [],
        copyBaseline: @escaping @MainActor () async throws -> NBT? = { nil }, copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil,
        input: InventoryInputSession? = nil, entityEquipment: Bool = false, properties: NBTPropertiesInputSession? = nil, tree: NBTTreeInput? = nil,
        roots: NBTRootSession? = nil
    ) {
        self._text = text
        self.dataVersion = dataVersion
        self.gameVersion = gameVersion ?? dataVersion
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
        sharedRoots = roots
        self.entityEquipment = entityEquipment
        let ownerRoots = roots ?? input?.roots ?? tree?.roots ?? NBTRootSession()
        _localRoots = State(initialValue: ownerRoots)
        _localEditor = State(initialValue: InventorySlotSession(worker: Self.worker, equipment: entityEquipment, roots: ownerRoots))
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
                    .onAppear { focused = true }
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
