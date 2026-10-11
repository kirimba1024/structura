import DataUI
import PixelUI
import Voxel
import Meshing
import Formats
import Assets
import Document
import Concurrency
import WorldModel
import SwiftUI

struct InventoryWorkspace: View {
    @Binding var text: String
    let entities: Bool
    let dataVersion: Int
    let materials: MaterialLibrary?
    let worker: WorkPool
    var copyBaseline: @MainActor () async throws -> NBT? = { nil }
    var copyItem: (@MainActor (InventoryItemCopy) -> Bool)? = nil
    var input: InventoryInputSession? = nil
    @State private var targets: [InventoryTarget] = []
    @State private var chosen = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if !targets.isEmpty {
                Picker("Owner / NBT list",selection: $chosen) {
                    ForEach(targets) { target in Text(target.label).tag(target.id) }
                }.pickerStyle(.menu)
                if let target = targets.first(where: { $0.id == chosen }) {
                    Text("NBT › "+target.id).font(Appearance.note).textSelection(.enabled)
                    InventoryGridPanel(text: $text,dataVersion: dataVersion,key: target.key,materials: materials,path: target.path,copyBaseline: copyBaseline,copyItem: copyItem,input: input).id(target.id)
                }
            } else { PanelNote(message.isEmpty ? "No supported inventory list in this NBT data. Use Fields or Raw NBT to inspect it." : message) }
        }.task(id: text) {
            let source = text
            do {
                let values = try await worker.runCancellable { check in
                    try InventoryTargets.read(SNBT.decode(source,check: check),entities: entities,check: check)
                }
                guard !Task.isCancelled,text == source else { return }
                targets = values; message = ""
                if !values.contains(where: { $0.id == chosen }) { chosen = values.first?.id ?? "" }
            } catch is CancellationError {}
            catch { if !Task.isCancelled { targets = []; message = error.localizedDescription } }
        }
    }
}
