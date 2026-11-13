import Assets
import Concurrency
import PixelUI
import SwiftUI
import Voxel
import WorldModel

package struct BlockMixturePanel: View {
    @Binding package var identifier: String
    @Binding package var expression: String
    @Binding package var seed: Int
    @Binding package var gradient: String
    package let materials: MaterialLibrary?
    package var mixtureUnavailable: String?
    @State private var form: BlockMixture?
    @State private var source: String?
    @State private var textShown = false
    @State private var propertiesShown = false

    package var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            HStack(spacing: Appearance.grid) {
                PixelChoiceToggle(
                    selection: Binding(
                        get: { !expression.isEmpty },
                        set: { mixture in
                            if mixture {
                                if mixtureUnavailable == nil { update(BlockMixture(entries: [.init(identifier: identifier)])) }
                            } else {
                                expression = ""
                            }
                        }), values: (false, true), symbol: { $0 ? "square.grid.3x3.fill" : "cube" }, title: { $0 ? "Material mixture" : "One material" },
                    detail: {
                        $0 ? "Choose blocks and their relative shares, such as stone and dirt in a 3 to 1 ratio." : "Use the chosen block for the whole result."
                    }
                ).disabled(reason: expression.isEmpty ? mixtureUnavailable : nil)
                IconActionButton(
                    "slider.horizontal.3", title: "Block properties", detail: "Choose supported property values for the result blocks.",
                    selected: propertiesShown
                ) { propertiesShown.toggle() }
                IconActionButton("curlybraces", title: "Mixture expression", detail: "Show the exact mixture text without changing it.", selected: textShown) {
                    textShown.toggle()
                }
            }
            if expression.isEmpty {
                ResourcePicker(identifier: $identifier, materials: materials, kind: "block", catalogFirst: true, showsIdentifier: false)
                if propertiesShown { BlockStateFields(identifier: $identifier, materials: materials) }
            } else if let form, source?.utf8.elementsEqual(expression.utf8) == true {
                HStack(spacing: Appearance.grid) {
                    Text("Material").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Parts").frame(width: 64)
                    Text("Share").frame(width: 36, alignment: .trailing)
                    Color.clear.frame(width: Appearance.controlHeight, height: 1)
                }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                ForEach(form.entries.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: Appearance.grid) {
                        entry(index, in: form)
                        if propertiesShown {
                            BlockStateFields(
                                identifier: Binding(
                                    get: { form.entries[index].identifier },
                                    set: { id in
                                        var next = self.form ?? form
                                        guard next.entries.indices.contains(index) else { return }
                                        next.entries[index].identifier = id
                                        update(next)
                                    }), materials: materials)
                        }
                    }
                }
                IconActionButton(
                    "plus", title: "Add mixture material", detail: "Add another material with its own share.",
                    disabledReason: form.entries.count >= 64 ? "A mixture supports at most 64 materials" : nil
                ) {
                    var next = form
                    next.entries.append(.init(identifier: identifier))
                    update(next)
                }
                HStack(spacing: Appearance.grid) {
                    ForEach(["Random", "X", "Y", "Z"], id: \.self) { value in
                        IconActionButton(
                            value == "Random"
                                ? "dice" : value == "X" ? "arrow.left.and.right" : value == "Y" ? "arrow.up.and.down" : "arrow.up.right.and.arrow.down.left",
                            title: value == "Random" ? "Random mixture" : "Gradient along " + value,
                            detail: value == "Random"
                                ? "Distribute material shares using the saved seed." : "Distribute material shares along the selection's " + value + " axis.",
                            selected: gradient == value
                        ) { gradient = value }
                    }
                    if gradient == "Random" {
                        Text("Seed").font(Appearance.note)
                        PixelIntegerField(
                            "Mixture seed", value: $seed, range: Int(Int32.min)...Int(Int32.max),
                            detail: "Repeat the same random distribution using the same number."
                        ).frame(width: 88)
                    }
                }
            } else if source?.utf8.elementsEqual(expression.utf8) == true {
                PanelNote("This mixture stays in text until its entries and positive shares are valid.")
            }
            if textShown || !expression.isEmpty && form == nil, source?.utf8.elementsEqual(expression.utf8) == true {
                TextField("Mixture expression", text: $expression).modifier(PixelTextFieldAppearance()).hoverHint(
                    "Mixture expression\nExample: 3 * stone; 1 * dirt. Each share is a whole number from 1 to 1,000,000.")
            }
        }.task(id: NBTString(expression)) {
            let text = expression
            do {
                let value = try await WorkPool.inventory.runCancellable { check in
                    try check()
                    return BlockMixture(expression: text)
                }
                guard !Task.isCancelled, expression.utf8.elementsEqual(text.utf8) else { return }
                form = value
                source = text
            } catch {}
        }
    }

    private func entry(_ index: Int, in value: BlockMixture) -> some View {
        let total = max(1, value.entries.reduce(0) { $0 + $1.weight })
        return HStack(spacing: Appearance.grid) {
            ResourcePicker(
                identifier: Binding(
                    get: { value.entries[index].identifier },
                    set: { id in
                        var next = form ?? value
                        guard next.entries.indices.contains(index) else { return }
                        next.entries[index].identifier = id
                        update(next)
                    }), materials: materials, kind: "block", catalogFirst: true, showsIdentifier: false)
            PixelIntegerField(
                "Material share",
                value: Binding(
                    get: { value.entries[index].weight },
                    set: { weight in
                        var next = form ?? value
                        guard next.entries.indices.contains(index) else { return }
                        next.entries[index].weight = weight
                        update(next)
                    }), range: 1...1_000_000, detail: "Positive whole parts of this material. The percentage shows its share of all parts."
            ).frame(width: 64)
            Text("\(Int((Double(value.entries[index].weight) * 100 / Double(total)).rounded()))%").font(Appearance.note).monospacedDigit().frame(
                width: 36, alignment: .trailing)
            IconActionButton(
                "minus", title: "Remove mixture material", detail: "Remove this row from the mixture.",
                disabledReason: value.entries.count <= 1 ? "Keep one material, or choose One material to leave this mixture" : nil
            ) {
                var next = value
                next.entries.remove(at: index)
                update(next)
            }
        }
    }

    private func update(_ value: BlockMixture) {
        form = value
        source = value.expression
        expression = value.expression
    }

    package init(
        identifier: Binding<String>, expression: Binding<String>, seed: Binding<Int>, gradient: Binding<String>, materials: MaterialLibrary?,
        mixtureUnavailable: String? = nil
    ) {
        self._identifier = identifier
        self._expression = expression
        self._seed = seed
        self._gradient = gradient
        self.materials = materials
        self.mixtureUnavailable = mixtureUnavailable
    }
}
