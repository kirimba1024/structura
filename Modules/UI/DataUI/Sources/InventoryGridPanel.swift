import PixelUI
import Voxel
import Meshing
import MapsCore
import Formats
import Assets
import Document
import WorldModel
import SwiftUI

package struct InventoryGridPanel: View {
    @Binding  package var text: String
    package let dataVersion: Int
    package var key = "Items"
    package var player = false
    package var materials: MaterialLibrary?
    package var acceptance = "Preview NBT, then Apply to accept."
    package var path: [NBTPath.Component] = []
    package var copyBaseline: @MainActor () async throws -> NBT? = { nil }
    package var copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil
    package var input: InventoryInputSession? = nil
    @State private var entries: [Int: NBT] = [:]
    @State private var slots = Array(0..<27)
    @State private var localEditor = InventorySlotSession(worker: Self.worker)
    private var editor: InventorySlotSession { input?.editor(key: key,path: path,dataVersion: dataVersion) ?? localEditor }
    @State private var problem = ""
    @State private var icons: [String: CGImage] = [:]
    @State private var iconFingerprint: Data?
    @State private var loot = false
    @State private var ready = false
    @State private var equipmentIsSeparate = false
    @State private var itemPaths: [Int: [NBTPath.Component]] = [:]
    @State private var slotNumber = "0"
    private struct Request: Hashable {
        let text: String
        let key: String
        let path: [NBTPath.Component]
        let player: Bool
        let materials: Data?
    }
    private static let worker = InventoryInputSession.worker

    package var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if loot { PanelNote("Loot has not been generated in this container. The stored slots below are empty until Minecraft opens it.") }
            if !equipment.isEmpty {
                Text("Equipment · Inventory slots").font(Appearance.note)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(),spacing: 4),count: 5),spacing: 4) {
                    ForEach(equipment,id: \.rawValue) { slot in
                        VStack(spacing: 4) {
                            Text(slot.label).font(.system(size: 11)).lineLimit(1)
                            slotButton(slot.rawValue)
                        }
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(),spacing: 2),count: 9),spacing: 2) {
                ForEach(slots.filter { slot in !equipment.contains { $0.rawValue == slot } },id: \.self) { slot in slotButton(slot) }
            }
            DisclosureGroup("Other slot…") {
                HStack(spacing: 4) {
                    Text("Slot").font(Appearance.note)
                    TextField("−128…127",text: $slotNumber).modifier(PixelTextFieldAppearance()).frame(width: 88).onSubmit { selectSlotNumber() }
                    Button("Select slot") { selectSlotNumber() }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editor.busy || !ready)
                }
            }
            Text(slotName(editor.selected)+" · "+(entries[editor.selected] == nil ? "Empty" : ObjectNames.display(entries[editor.selected]?["id"]?.text ?? ""))).font(Appearance.note)
            ResourcePicker(identifier: Binding(get: { editor.item },set: { editor.item = $0 }),materials: materials)
            HStack(spacing: 4) {
                Text("Count").font(Appearance.note)
                TextField("Count",text: Binding(get: { editor.countText },set: { editor.countText = $0 })).modifier(PixelTextFieldAppearance()).frame(width: 60).onSubmit { acceptInput() }
                Button("Set slot") { acceptInput() }.disabled(editor.busy || !ready)
                Button("Empty") { update(0) }.disabled(editor.busy || !ready)
            }.buttonStyle(PixelButtonStyle(expands: true))
            if copyItem != nil {
                Button("Edit item copy") { copySelectedItem() }
                    .buttonStyle(PixelButtonStyle(expands: true)).disabled(editor.busy || !ready || entries[editor.selected] == nil)
                    .help("Includes the current ID and Count in the NBT draft, then opens a copy in Individual. The source file is unchanged.")
            }
            ScrollView {
                PanelNote(note).frame(maxWidth: .infinity,alignment: .leading)
            }.frame(height: 44)
            DisclosureGroup("Item data…") {
                if let path = itemPaths[editor.selected] {
                    NBTTreePanel(text: $text,expanded: true,paths: [path],worker: Self.worker).id(path)
                } else { PanelNote("Select an occupied slot to inspect its components and NBT.") }
            }
        }.task(id: Request(text: text,key: key,path: path,player: player,materials: materials?.fingerprint)) { await refresh() }
            .onAppear { slotNumber = String(editor.selected) }
            .onChange(of: editor.selected) { _,slot in slotNumber = String(slot) }
            .onDisappear { editor.cancel() }
            .onChange(of: key) { _,_ in input?.cancel(); localEditor.cancel() }
            .onChange(of: path) { _,_ in input?.cancel(); localEditor.cancel() }
    }

    private var equipment: [PlayerEquipmentSlot] { player && key == "Inventory" && !equipmentIsSeparate ? PlayerEquipmentSlot.allCases : [] }
    private var note: String {
        if !problem.isEmpty { return problem }
        if !editor.message.isEmpty { return editor.hasInputChanges ? editor.message+"\nNew ID or Count input is waiting." : editor.message }
        return editor.hasInputChanges ? "New ID or Count input · Set slot, Preview or Edit item copy will check it. Switching sections keeps this input." : ""
    }
    private func slotName(_ slot: Int) -> String {
        equipment.first { $0.rawValue == slot }?.label ?? "Slot \(slot)"
    }
    private func slotHelp(_ slot: Int) -> String {
        slotName(slot)+" (Slot \(slot)): "+(entries[slot]?["id"]?.text.map(ObjectNames.display) ?? "Empty")
    }

    private func slotButton(_ slot: Int) -> some View {
        Button {
            guard ready else { return }
            editor.select(slot,entries: entries,source: text,key: key,path: path,dataVersion: dataVersion,acceptance: acceptance,current: { text },accept: { text = $0 })
        } label: {
            ZStack(alignment: .bottomTrailing) {
                if let name = entries[slot]?["id"]?.text {
                    if let icon = icons[name] {
                        Image(decorative: icon,scale: 1).resizable().interpolation(.none).scaledToFit().padding(2)
                    } else {
                        Text(String(ObjectNames.display(name).prefix(2))).font(Appearance.note).frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .center)
                    }
                    if let amount = ItemStackSchema.countTag(in: entries[slot])?.integer {
                        Text(String(amount)).font(.system(size: 10,weight: .bold,design: .monospaced)).padding(1).background(Appearance.paper.opacity(0.85))
                    }
                } else {
                    Text(equipment.contains { $0.rawValue == slot } ? "Empty" : String(slot)).font(.system(size: 9)).foregroundStyle(Appearance.muted).padding(2)
                }
            }.frame(height: 30).frame(maxWidth: .infinity).background(Appearance.input)
                .border(editor.selected == slot ? Appearance.accent : Appearance.muted,width: editor.selected == slot ? 2 : 1).contentShape(Rectangle())
        }.buttonStyle(.plain).help(slotHelp(slot)).accessibilityLabel(slotHelp(slot))
    }

    private func update(_ amount: Int) {
        guard ready else { return }
        editor.update(amount,source: text,key: key,path: path,dataVersion: dataVersion,acceptance: acceptance,
                      current: { text },accept: { text = $0 })
    }

    private func selectSlotNumber() {
        guard ready else { return }
        editor.select(Int(slotNumber.trimmingCharacters(in: .whitespacesAndNewlines)),entries: entries,source: text,key: key,path: path,dataVersion: dataVersion,acceptance: acceptance,current: { text },accept: { text = $0 })
    }

    private func acceptInput() {
        guard ready else { return }
        editor.acceptInput(source: text,key: key,path: path,dataVersion: dataVersion,acceptance: acceptance,current: { text },accept: { text = $0 })
    }

    private func copySelectedItem() {
        guard ready,let copyItem else { return }
        editor.copyItem(source: text,key: key,path: path,dataVersion: dataVersion,baseline: copyBaseline,
                        current: { text },updateSource: { text = $0 },accept: copyItem)
    }

    private func refresh() async {
        ready = false
        let source = text,key = key,player = player,materials = materials,path = NBTPath(components: path)
        let cachedNames = iconFingerprint == materials?.fingerprint ? Set(icons.keys) : []
        do {
            try await Task.sleep(for: .milliseconds(35))
            let result = try await Self.worker.runCancellable { check in
                let document = try SNBT.decode(source,check: check)
                guard let root = path.value(in: document) else { throw WorldError.invalid("This inventory no longer exists") }
                let values = try InventoryEditing.items(root,key: key)
                let entries = Dictionary(uniqueKeysWithValues: values.map { ($0["Slot"]!.integer!,$0) })
                let slots = try InventoryEditing.visibleSlots(root,key: key,player: player)
                var images: [String: RasterImage] = [:]
                if let materials {
                    for name in Set(values.compactMap { $0["id"]?.text }).subtracting(cachedNames) {
                        try check()
                        if let image = try? InventoryItemIcon.image(name,materials: materials) { images[name] = image }
                    }
                }
                let paths = Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.element["Slot"]!.integer!,path.components+[.key(key),.index($0.offset)]) })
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
    package init(text: Binding<String>, dataVersion: Int, key: String = "Items", player: Bool = false, materials: MaterialLibrary? = nil, acceptance: String = "Preview NBT, then Apply to accept.", path: [NBTPath.Component] = [], copyBaseline: @escaping @MainActor () async throws -> NBT? = { nil }, copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil, input: InventoryInputSession? = nil) {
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
    }
}
