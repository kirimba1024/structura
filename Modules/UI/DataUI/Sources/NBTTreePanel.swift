import Concurrency
import DataEditing
import Document
import Meshing
import PixelUI
import SwiftUI
import WorldModel

package struct NBTTreePanel: View {
    @Binding package var text: String
    @State private var fields: NBTFieldSession
    @State private var input: NBTTreeInput
    @State private var writing: Task<Void, Never>?
    @State private var writeID = UUID()
    @State private var expandedPanel: Bool
    package let fillsSpace: Bool
    package let showsHeader: Bool
    package let focusPath: [NBTPath.Component]?
    @State private var focused = false
    @FocusState private var valueFocused: Bool
    package let player: Bool
    package let paths: [[NBTPath.Component]]?
    private let worker: WorkPool
    private let properties: NBTPropertiesInputSession?
    private let inventory: InventoryInputSession?
    private struct Request: Hashable {
        let text: NBTString
        let search: String
        let paths: [[NBTPath.Component]]?
    }
    private var root: NBT? { fields.root }

    package init(
        text: Binding<String>, expanded: Bool = false, fillsSpace: Bool = false, showsHeader: Bool = true, focusPath: [NBTPath.Component]? = nil,
        player: Bool = false, paths: [[NBTPath.Component]]? = nil, worker: WorkPool, input: NBTTreeInput? = nil,
        properties: NBTPropertiesInputSession? = nil, inventory: InventoryInputSession? = nil
    ) {
        _text = text
        let input = input ?? NBTTreeInput()
        _fields = State(initialValue: input.fieldSession(worker: worker))
        _input = State(initialValue: input)
        _expandedPanel = State(initialValue: expanded)
        self.fillsSpace = fillsSpace
        self.showsHeader = showsHeader
        self.focusPath = focusPath
        self.player = player
        self.paths = paths
        self.worker = worker
        self.properties = properties
        self.inventory = inventory
    }

    package var body: some View {
        Group {
            if showsHeader {
                DisclosureGroup(paths == nil ? "All fields" : "Section fields", isExpanded: $expandedPanel) { content }
            } else {
                content
            }
        }
        .task(id: Request(text: NBTString(text), search: input.search, paths: paths)) {
            await fields.refresh(text, search: input.search, paths: paths)
            guard !Task.isCancelled else { return }
            updateSelection()
        }
        .onDisappear(perform: cancelWriting)
        .onChange(of: text) { _, _ in cancelWriting() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let paths {
                Text("NBT › " + paths.map { NBTOutline.row(.compound([:]), path: $0).pathText }.joined(separator: " · "))
                    .font(Appearance.note).lineLimit(2).textSelection(.enabled)
            }
            TextField("Find a field or value", text: $input.search).modifier(PixelTextFieldAppearance())
            if let root {
                NBTOutlineView(
                    root: root, revision: fields.rootID, paths: paths, matches: input.search.isEmpty ? nil : fields.rows, expanded: $input.expanded,
                    input: input,
                    choose: { choose($0, inline: $1) }, accept: { set($0, id: input.field?.id) }, cancel: cancelInput
                )
                .frame(height: fillsSpace ? nil : 200).frame(maxHeight: fillsSpace ? .infinity : nil)
                if !input.search.isEmpty, fields.rows.count >= 200 { PanelNote("Showing the first 200 matches; refine the search to see more.") }
                if let field = input.field, !field.inline || !input.search.isEmpty && !fields.rows.contains(where: { $0.path == field.row.path }) {
                    editor(field.row)
                } else if let field = input.field, !field.feedback.isEmpty {
                    PanelNote(field.feedback)
                }
            } else {
                PanelNote(fields.problem)
            }
        }
    }

    @ViewBuilder private func editor(_ row: NBTRow) -> some View {
        let id = input.field?.id
        let feedback = input.field?.feedback ?? ""
        Text("\(row.pathText) · \(NBTOutline.typeName(row.tag))").font(Appearance.note).lineLimit(2).textSelection(.enabled)
        if row.editable {
            PixelActionGroup {
                valueEditor(row)
                IconActionButton("checkmark", title: "Set field", detail: "Validate this value and update the current operation.") { set(row, id: id) }
                    .disabled(
                        writing != nil)
                IconActionButton(
                    "xmark", title: "Cancel field", detail: "Discard this field's unfinished value and keep the current NBT text."
                ) {
                    guard input.field?.id == id else { return }
                    cancelInput()
                }.accessibilityIdentifier("nbt.cancelField")
            }
            PanelNote(feedback.isEmpty ? hint(row) : feedback)
        } else {
            PanelNote("Edit lists, compounds and arrays in the NBT text below.")
        }
    }

    @ViewBuilder private func valueEditor(_ row: NBTRow) -> some View {
        let id = input.field?.id
        let draft = Binding(
            get: { input.field?.id == id && input.field?.row.path == row.path ? input.field?.draft ?? "" : "" },
            set: { value in
                guard input.field?.id == id, input.field?.row.path == row.path else { return }
                input.field?.draft = value
            })
        if let rule = player ? NBTFieldRule.player(row.path) : nil, !rule.choices.isEmpty {
            PixelPicker(
                title: "Value",
                selection: Binding(
                    get: { draft.wrappedValue },
                    set: {
                        draft.wrappedValue = $0
                        set(row, id: id)
                    }), values: rule.choices.map(\.value), label: { value in rule.choices.first { $0.value == value }?.label ?? value })
        } else {
            TextField("Value", text: draft).modifier(PixelTextFieldAppearance()).focused($valueFocused).onSubmit { set(row, id: id) }
                .accessibilityLabel(row.pathText).onExitCommand(perform: cancelInput)
        }
    }

    private func hint(_ row: NBTRow) -> String {
        (player ? NBTFieldRule.player(row.path)?.hint : nil) ?? NBTFieldRule.typeHint(row.tag)
    }

    private func choose(_ row: NBTRow, inline: Bool = false) {
        guard fields.source?.utf8.elementsEqual(text.utf8) == true, let root, let value = NBTPath(components: row.path).value(in: root) else { return }
        cancelWriting()
        valueFocused = false
        input.choose(row, value: value, source: text, inline: inline)
        for depth in 1..<max(1, row.path.count) { input.expanded.insert(Array(row.path.prefix(depth))) }
    }

    private func set(_ row: NBTRow, id fieldID: UUID?) {
        guard let field = input.field, field.id == fieldID, field.row.path == row.path, field.row.editable, field.source.utf8.elementsEqual(text.utf8),
            writing == nil
        else { return }
        let source = text
        let id = UUID()
        writeID = id
        writing = Task {
            defer { if writeID == id { writing = nil } }
            do {
                if let properties, let inventory {
                    try await NBTInputPreparation.setField(
                        current: { text }, update: { text = $0 }, tree: input, properties: properties, inventory: inventory, worker: worker, player: player)
                } else {
                    guard let updated = try await input.replacing(field, using: fields, player: player), !Task.isCancelled, text.utf8.elementsEqual(source.utf8)
                    else { return }
                    text = updated
                    input.accept(field, source: updated)
                }
                valueFocused = false
            } catch is CancellationError {} catch { if !Task.isCancelled, input.field?.id == field.id { input.field?.feedback = error.localizedDescription } }
        }
    }

    private func cancelWriting() {
        writeID = UUID()
        writing?.cancel()
        writing = nil
    }

    private func cancelInput() {
        cancelWriting()
        valueFocused = false
        input.discard()
    }

    private func updateSelection() {
        if let root {
            if !focused, input.field == nil, let focusPath, let value = NBTPath(components: focusPath).value(in: root) {
                choose(NBTOutline.row(value, path: focusPath))
                focused = true
            }
            input.refresh(root, source: text)
        } else if !input.hasChanges {
            input.discard()
        }
    }
}
