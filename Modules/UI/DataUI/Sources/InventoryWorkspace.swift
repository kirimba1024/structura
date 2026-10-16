import DataEditing
import PixelUI
import Meshing
import Formats
import Assets
import Document
import Concurrency
import WorldModel
import SwiftUI

package struct InventoryWorkspace: View {
    @Binding  package var text: String
    package let entities: Bool
    package let dataVersion: Int
    package let materials: MaterialLibrary?
    package let worker: WorkPool
    package var copyBaseline: @MainActor () async throws -> NBT? = { nil }
    package var copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil
    package var input: InventoryInputSession? = nil
    package var acceptance = "Apply changes or Save changes to finish."
    package var properties: NBTPropertiesInputSession? = nil
    package var catalogHeight: CGFloat? = nil
    @State private var targets: [InventoryTarget] = []
    @State private var chosen = ""
    @State private var message = ""

    package var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if !targets.isEmpty {
                if let target = targets.first(where: { $0.id == chosen }) {
                    HStack(spacing: 4) {
                        if targets.count > 1 {
                            Picker("Inventory", selection: $chosen) {
                                ForEach(targets) { target in Text(targetName(target)).tag(target.id) }
                            }.labelsHidden().pickerStyle(.menu)
                        } else {
                            Text(targetName(target)).font(Appearance.note)
                        }
                        PanelHelp(target.label)
                        Spacer(minLength: 0)
                    }.frame(height: 28)
                    InventoryGridPanel(
                        text: $text, dataVersion: dataVersion, key: target.key, materials: materials, acceptance: acceptance, path: target.path,
                        copyBaseline: copyBaseline, copyItem: target.equipment ? nil : copyItem, input: input, entityEquipment: target.equipment,
                        properties: properties, catalogHeight: catalogHeight
                    ).id(target.id)
                }
            } else { PanelNote(message.isEmpty ? "This object has no supported inventory. Advanced keeps all of its stored data available." : message) }
        }.task(id: text) {
            let source = text
            do {
                let values = try await worker.runCancellable { check in
                    try InventoryTargets.read(SNBT.decode(source,check: check),entities: entities,includeEquipment: true,check: check)
                }
                guard !Task.isCancelled,text == source else { return }
                targets = values; message = ""
                if !values.contains(where: { $0.id == chosen }) { chosen = values.first?.id ?? "" }
            } catch is CancellationError {}
            catch { if !Task.isCancelled { targets = []; message = error.localizedDescription } }
        }
    }
    private func targetName(_ target: InventoryTarget) -> String {
        (target.owner.hasPrefix("minecraft:") ? ObjectNames.display(target.owner) : target.owner) + (target.equipment ? " · Equipment" : "")
    }
    package init(
        text: Binding<String>, entities: Bool, dataVersion: Int, materials: MaterialLibrary?, worker: WorkPool,
        copyBaseline: @escaping @MainActor () async throws -> NBT? = { nil }, copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil,
        input: InventoryInputSession? = nil, acceptance: String = "Apply changes or Save changes to finish.", properties: NBTPropertiesInputSession? = nil,
        catalogHeight: CGFloat? = nil
    ) {
        self._text = text
        self.entities = entities
        self.dataVersion = dataVersion
        self.materials = materials
        self.worker = worker
        self.copyBaseline = copyBaseline
        self.copyItem = copyItem
        self.input = input
        self.acceptance = acceptance
        self.properties = properties
        self.catalogHeight = catalogHeight
    }
}
