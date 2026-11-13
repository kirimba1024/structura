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
    package let height: ClosedRange<Int>
    package var reference = ""
    package var title = "Destination blocks"
    @State private var form: BlockConditionSet?
    @State private var source: String?
    @State private var textShown = false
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
                IconActionButton(
                    "curlybraces", title: "Condition expression", detail: "Show the exact condition text. Switching views keeps the complete expression.",
                    selected: textShown
                ) { textShown.toggle() }
                IconActionButton(
                    "xmark", title: "Clear conditions", detail: "Allow all destination blocks within the selected area.",
                    disabledReason: expression.isEmpty ? "No condition is active" : nil
                ) { update(BlockConditionSet()) }
            }
            if let form, source?.utf8.elementsEqual(expression.utf8) == true {
                controls(form)
            } else if source?.utf8.elementsEqual(expression.utf8) == true {
                PanelNote("This expression is kept in text because these controls cannot represent it without changing its meaning.")
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Reading block conditions")
            }
            if textShown || form == nil, source?.utf8.elementsEqual(expression.utf8) == true {
                TextField("Condition expression", text: $expression).modifier(PixelTextFieldAppearance())
                    .hoverHint("Exact block condition\nExamples: stone | dirt; solid & y=0..64. Complex conditions stay in this field unchanged.")
            }
            if let failure { PanelNote(failure).foregroundStyle(.red) }
        }.task(id: Request(expression: NBTString(expression), reference: reference, materials: materials?.fingerprint)) {
            let text = expression
            let reference = reference
            let materials = materials
            do {
                let result: (BlockConditionSet?, [String: [String]], String?) = try await WorkPool.inventory.runCancellable { check in
                    try check()
                    let parsed = BlockConditionSet(expression: text)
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
                PixelIconToggle(
                    "arrow.up.and.down", title: "Limit height", detail: "Restrict destination blocks to an inclusive range of Y coordinates.",
                    isOn: Binding(
                        get: { value.height != nil },
                        set: { enabled in
                            var next = value
                            next.height = enabled ? height : nil
                            update(next)
                        }))
            }
            if let range = value.height {
                HStack(spacing: Appearance.grid) {
                    Text("From").font(Appearance.note)
                    PixelIntegerField(
                        "Minimum height",
                        value: Binding(
                            get: { range.lowerBound },
                            set: { low in
                                var next = value
                                next.height = low...range.upperBound
                                update(next)
                            }), range: min(height.lowerBound, range.lowerBound)...range.upperBound, axis: 1,
                        detail: "Lowest destination block Y included in this condition.")
                    Text("to").font(Appearance.note)
                    PixelIntegerField(
                        "Maximum height",
                        value: Binding(
                            get: { range.upperBound },
                            set: { high in
                                var next = value
                                next.height = range.lowerBound...high
                                update(next)
                            }), range: range.lowerBound...max(height.upperBound, range.upperBound), axis: 1,
                        detail: "Highest destination block Y included in this condition.")
                    Text("blocks").font(Appearance.note)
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
                    IconActionButton("minus", title: "Remove property condition", detail: "Stop restricting the destination by " + key + ".") {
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
                        "plus", title: "Add property condition", detail: "Choose a supported value for the reference block's property.",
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
        expression: Binding<String>, materials: MaterialLibrary?, height: ClosedRange<Int>, reference: String = "", title: String = "Destination blocks"
    ) {
        self._expression = expression
        self.materials = materials
        self.height = height
        self.reference = reference
        self.title = title
    }
}
