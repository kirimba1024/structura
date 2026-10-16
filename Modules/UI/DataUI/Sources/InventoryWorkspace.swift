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
    @State private var targets: [InventoryTarget] = []
    @State private var chosen = ""
    @State private var message = ""

    package var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if !targets.isEmpty {
                Picker("Owner / NBT list",selection: $chosen) {
                    ForEach(targets) { target in Text(target.label).tag(target.id) }
                }.pickerStyle(.menu)
                if let target = targets.first(where: { $0.id == chosen }) {
                    Text((target.equipment ? "" : "NBT › ")+target.id).font(Appearance.note).textSelection(.enabled)
                    InventoryGridPanel(text: $text,dataVersion: dataVersion,key: target.key,materials: materials,path: target.path,copyBaseline: copyBaseline,copyItem: target.equipment ? nil : copyItem,input: input,entityEquipment: target.equipment).id(target.id)
                }
            } else { PanelNote(message.isEmpty ? "No supported inventory list in this NBT data. Use Fields or Raw NBT to inspect it." : message) }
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
    package init(text: Binding<String>, entities: Bool, dataVersion: Int, materials: MaterialLibrary?, worker: WorkPool, copyBaseline: @escaping @MainActor () async throws -> NBT? = { nil }, copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil, input: InventoryInputSession? = nil) {
        self._text = text
        self.entities = entities
        self.dataVersion = dataVersion
        self.materials = materials
        self.worker = worker
        self.copyBaseline = copyBaseline
        self.copyItem = copyItem
        self.input = input
    }
}
