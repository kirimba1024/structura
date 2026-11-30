import Assets
import Concurrency
import Formats
import PixelUI
import SwiftUI
import WorldModel

package struct BlockStateFields: View {
    @Binding package var identifier: String
    package let materials: MaterialLibrary?
    @State private var definition: Definition?
    private struct Request: Hashable {
        let name: String
        let materials: Data?
    }

    private struct Definition {
        let request: Request
        let properties: [String: [String]]
        var failure: String? = nil
    }

    package var body: some View {
        let parsed = Result { try BlockState(identifier: identifier) }
        let request = (try? parsed.get()).map { Request(name: $0.name, materials: materials?.fingerprint) }
        Group {
            switch parsed {
            case .failure(let error):
                PanelNote(error.localizedDescription).foregroundStyle(.red)
            case .success(let state):
                if let definition, definition.request == request {
                    if let failure = definition.failure {
                        PanelNote(failure).foregroundStyle(.red)
                    } else if definition.properties.isEmpty {
                        PanelNote("This block has no saved properties.")
                    } else {
                        fields(for: state, properties: definition.properties)
                    }
                } else {
                    PanelNote("Reading block properties…")
                }
            }
        }.task(id: request) {
            guard let request else { return }
            let materials = materials
            do {
                let properties = try await WorkPool.inventory.runCancellable { check in
                    try check()
                    let catalog = try materials?.blockCatalog.get() ?? BlockCatalog.shared.get()
                    guard let definition = catalog.blocks[request.name] else {
                        throw WorldError.invalid("Block properties are unavailable for " + request.name)
                    }
                    return definition.properties
                }
                guard !Task.isCancelled else { return }
                definition = Definition(request: request, properties: properties)
            } catch {
                guard !Task.isCancelled else { return }
                definition = Definition(request: request, properties: [:], failure: error.localizedDescription)
            }
        }
    }

    private func fields(for state: BlockState, properties: [String: [String]]) -> some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            ForEach(properties.keys.sorted(), id: \.self) { key in
                HStack(spacing: Appearance.grid) {
                    Text(key).font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                    PixelPicker(
                        title: key,
                        selection: Binding(
                            get: { state.properties[key] ?? "" },
                            set: { value in
                                guard let current = try? BlockState(identifier: identifier), current.name == state.name else { return }
                                var next = current.properties
                                next[key] = value.isEmpty ? nil : value
                                identifier = BlockState(name: current.name, properties: next).identifier
                            }), values: [""] + (properties[key] ?? []), label: { $0.isEmpty ? "Automatic" : $0 }
                    )
                    .hoverHint(
                        "Block property · " + key
                            + "\nAutomatic uses the operation's defaults or compatible source properties. Choosing a value makes it explicit.")
                }
            }
        }
    }

    package init(identifier: Binding<String>, materials: MaterialLibrary?) {
        self._identifier = identifier
        self.materials = materials
    }
}
