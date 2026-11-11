import Assets
import Concurrency
import Formats
import PixelUI
import SwiftUI
import WorldModel

package struct BlockStateFields: View {
    @Binding package var identifier: String
    package let materials: MaterialLibrary?
    @State private var state: BlockState?
    @State private var properties: [String: [String]] = [:]
    @State private var source = ""
    @State private var failure: String?
    private struct Request: Hashable {
        let identifier: NBTString
        let materials: Data?
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            if source.utf8.elementsEqual(identifier.utf8), let state {
                if properties.isEmpty { PanelNote("This block has no saved properties.") }
                ForEach(properties.keys.sorted(), id: \.self) { key in
                    HStack(spacing: Appearance.grid) {
                        Text(key).font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                        PixelPicker(
                            title: key,
                            selection: Binding(
                                get: { state.properties[key] ?? "" },
                                set: { value in
                                    guard identifier.utf8.elementsEqual(source.utf8) else { return }
                                    var next = state.properties
                                    next[key] = value.isEmpty ? nil : value
                                    identifier = BlockState(name: state.name, properties: next).identifier
                                }), values: [""] + (properties[key] ?? []), label: { $0.isEmpty ? "Automatic" : $0 }
                        )
                        .hoverHint(
                            "Block property · " + key
                                + "\nAutomatic uses the operation's defaults or compatible source properties. Choosing a value makes it explicit.")
                    }
                }
            }
            if source.utf8.elementsEqual(identifier.utf8), let failure { PanelNote(failure).foregroundStyle(.red) }
        }.task(id: Request(identifier: NBTString(identifier), materials: materials?.fingerprint)) {
            let input = identifier
            let materials = materials
            do {
                let result = try await WorkPool.inventory.runCancellable { check in
                    try check()
                    let state = try BlockState(identifier: input)
                    let catalog = try materials?.blockCatalog.get() ?? BlockCatalog.shared.get()
                    guard let definition = catalog.blocks[state.name] else { throw WorldError.invalid("Block properties are unavailable for " + state.name) }
                    return (state, definition.properties)
                }
                guard !Task.isCancelled, identifier.utf8.elementsEqual(input.utf8) else { return }
                state = result.0
                properties = result.1
                source = input
                failure = nil
            } catch {
                guard !Task.isCancelled, identifier.utf8.elementsEqual(input.utf8) else { return }
                state = nil
                properties = [:]
                source = input
                failure = error.localizedDescription
            }
        }
    }

    package init(identifier: Binding<String>, materials: MaterialLibrary?) {
        self._identifier = identifier
        self.materials = materials
    }
}
