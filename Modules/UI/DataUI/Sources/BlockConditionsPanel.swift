import Assets
import Concurrency
import Formats
import PixelUI
import SwiftUI
import Voxel
import WorldModel

package struct BlockConditionsPanel: View {
    @Binding package var expression: String
    package let materials: MaterialLibrary?
    package var reference = ""
    package var title = "Destination blocks"
    package var showsClearAction = true
    package var preservedDetail = "Existing conditions are preserved. Clear conditions to replace them with these controls."
    @State private var form: BlockConditionSet?
    @State private var source: String?
    @State private var property = ""
    @State private var knownProperties: [String: [String]] = [:]
    @State private var failure: String?
    private struct Request: Hashable {
        let expression: NBTString
        let reference: String
        let materials: Data?
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            HStack(spacing: Appearance.grid) {
                Text(title).font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                if showsClearAction {
                    IconActionButton(
                        "xmark", title: "Clear conditions", detail: "Allow all destination blocks within the selected area.",
                        disabledReason: expression.isEmpty ? "No condition is active" : nil
                    ) { update(BlockConditionSet()) }
                }
            }
            if let form, source?.utf8.elementsEqual(expression.utf8) == true {
                controls(form)
            } else if source?.utf8.elementsEqual(expression.utf8) == true {
                PanelNote(preservedDetail)
                Text(expression).font(Appearance.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Reading block conditions")
            }
            if let failure { PanelNote(failure).foregroundStyle(.red) }
        }.task(id: Request(expression: NBTString(expression), reference: reference, materials: materials?.fingerprint)) {
            let text = expression
            let reference = reference
            let materials = materials
            do {
                let result: (BlockConditionSet?, [String: [String]], String?) = try await WorkPool.inventory.runCancellable { check in
                    try check()
                    let predicate = try BlockExpression.predicate(text)
                    let parsed = BlockConditionSet(expression: text)
                    if predicate.hasHeightLimit, parsed == nil {
                        return (nil, [:], "The selection sets the area. Clear the existing height condition before continuing.")
                    }
                    let identifier = parsed?.included.first ?? reference
                    let name = (try? BlockState(identifier: identifier))?.name ?? identifier
                    guard !name.isEmpty else { return (parsed, [:], nil) }
                    do {
                        let catalog = try materials?.blockCatalog.get() ?? BlockCatalog.shared.get()
                        guard let definition = catalog.blocks[name] else { throw WorldError.invalid("Block properties are unavailable for " + name) }
                        return (parsed, definition.properties, nil)
                    } catch { return (parsed, [:], error.localizedDescription) }
                }
                guard !Task.isCancelled, expression.utf8.elementsEqual(text.utf8) else { return }
                form = result.0
                knownProperties = result.1
                source = text
                failure = result.2
                if !knownProperties.keys.contains(property) { property = knownProperties.keys.sorted().first ?? "" }
            } catch {
                guard !Task.isCancelled, expression.utf8.elementsEqual(text.utf8) else { return }
                form = nil
                source = text
                knownProperties = [:]
                failure = error.localizedDescription
            }
        }
    }

    private func controls(_ value: BlockConditionSet) -> some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            MaterialChoices(title: "Include materials", selection: binding(\.included, value), materials: materials)
            MaterialChoices(title: "Exclude materials", symbol: "minus.circle", selection: binding(\.excluded, value), materials: materials)
            HStack(spacing: Appearance.grid) {
                ForEach(BlockConditionSet.Contents.allCases, id: \.self) { contents in
                    IconActionButton(
                        contents == .any ? "square.stack.3d.up" : contents == .air ? "cloud" : "cube.fill",
                        title: contents == .any ? "Any block contents" : contents == .air ? "Air only" : "Non-air blocks",
                        detail: contents == .solid
                            ? "Include non-air blocks, including fluids and plants. Unavailable world data is never treated as air."
                            : "Restrict destination blocks within this area; source copies stay unchanged.",
                        selected: value.contents == contents
                    ) {
                        var next = value
                        next.contents = contents
                        update(next)
                    }
                }
            }
            if let range = value.height {
                PanelNote("The selection sets the area. A previous condition still limits Y to \(range.lowerBound)–\(range.upperBound).")
                TextActionButton(
                    "Use selected area", detail: "Remove only the old height limit. Keep the selected materials, properties and other conditions."
                ) {
                    var next = value
                    next.height = nil
                    update(next)
                }
            }
            ForEach(value.properties.keys.sorted(), id: \.self) { key in
                HStack(spacing: Appearance.grid) {
                    Text(key).font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                    PixelPicker(
                        title: key,
                        selection: Binding(
                            get: { value.properties[key] ?? "" },
                            set: { text in
                                var next = value
                                next.properties[key] = text
                                update(next)
                            }), values: knownProperties[key] ?? [value.properties[key] ?? ""], label: { $0 })
                    IconActionButton(CommandIcon.remove.symbol, title: "Remove property condition", detail: "Stop restricting the destination by " + key + ".")
                    {
                        var next = value
                        next.properties[key] = nil
                        update(next)
                    }
                }
            }
            if !knownProperties.isEmpty {
                HStack(spacing: Appearance.grid) {
                    PixelPicker(title: "Block property", selection: $property, values: knownProperties.keys.sorted(), label: { $0 })
                    IconActionButton(
                        CommandIcon.add.symbol, title: "Add property condition", detail: "Choose a supported value for the reference block's property.",
                        disabledReason: property.isEmpty || value.properties[property] != nil ? "Choose a property not already in this condition" : nil
                    ) {
                        guard let first = knownProperties[property]?.first else { return }
                        var next = value
                        next.properties[property] = first
                        update(next)
                    }
                }
            }
        }
    }

    private func binding<Value>(_ key: WritableKeyPath<BlockConditionSet, Value>, _ value: BlockConditionSet) -> Binding<Value> {
        Binding(
            get: { value[keyPath: key] },
            set: { updated in
                var next = form ?? value
                next[keyPath: key] = updated
                update(next)
            })
    }

    private func update(_ value: BlockConditionSet) {
        let text = value.expression
        form = value
        source = text
        expression = text
    }

    package init(
        expression: Binding<String>, materials: MaterialLibrary?, reference: String = "", title: String = "Destination blocks",
        showsClearAction: Bool = true, preservedDetail: String = "Existing conditions are preserved. Clear conditions to replace them with these controls."
    ) {
        self._expression = expression
        self.materials = materials
        self.reference = reference
        self.title = title
        self.showsClearAction = showsClearAction
        self.preservedDetail = preservedDetail
    }
}
