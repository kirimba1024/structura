import PixelUI
import DataEditing
import Meshing
import Document
import Concurrency
import WorldModel
import SwiftUI

package struct NBTTreePanel: View {
    @Binding  package var text: String
    @State private var fields: NBTFieldSession
    @State private var input: NBTTreeInput
    @State private var writing: Task<Void,Never>?
    @State private var writeID = UUID()
    @State private var expanded = Set<[NBTPath.Component]>()
    @State private var search = ""
    @State private var expandedPanel: Bool
    package let fillsSpace: Bool
    package let showsHeader: Bool
    package let focusPath: [NBTPath.Component]?
    @State private var focused = false
    @FocusState private var valueFocused: Bool
    package let player: Bool
    package let paths: [[NBTPath.Component]]?
    private struct Request: Hashable {
        let text: String
        let expanded: Set<[NBTPath.Component]>
        let search: String
        let paths: [[NBTPath.Component]]?
    }
    private var root: NBT? { fields.root }

    package init(text: Binding<String>,expanded: Bool = false,fillsSpace: Bool = false,showsHeader: Bool = true,focusPath: [NBTPath.Component]? = nil,player: Bool = false,paths: [[NBTPath.Component]]? = nil,worker: WorkPool,input: NBTTreeInput? = nil) {
        _text = text
        _fields = State(initialValue: NBTFieldSession(worker: worker))
        _input = State(initialValue: input ?? NBTTreeInput())
        _expandedPanel = State(initialValue: expanded)
        self.fillsSpace = fillsSpace
        self.showsHeader = showsHeader
        self.focusPath = focusPath
        self.player = player
        self.paths = paths
        _expanded = State(initialValue: Set(paths ?? []))
    }

    package var body: some View {
        Group {
            if showsHeader {
                DisclosureGroup(paths == nil ? "All fields" : "Section fields",isExpanded: $expandedPanel) { content }
            } else { content }
        }
        .task(id: Request(text: text,expanded: expanded,search: search,paths: paths)) {
            await fields.refresh(text,expanded: expanded,search: search,paths: paths,allExpanded: true)
            guard !Task.isCancelled else { return }
            updateSelection()
        }
        .onDisappear(perform: cancelWriting)
        .onChange(of: text) { _,_ in cancelWriting() }
    }

    private var content: some View {
        VStack(alignment: .leading,spacing: 6) {
            if let paths {
                Text("NBT › "+paths.map { NBTOutline.row(.compound([:]),path: $0).pathText }.joined(separator: " · "))
                    .font(Appearance.note).lineLimit(2).textSelection(.enabled)
            }
            TextField("Find a field or value",text: $search).modifier(PixelTextFieldAppearance())
            if root != nil {
                ScrollView {
                    LazyVStack(alignment: .leading,spacing: 0) {
                        ForEach(fields.rows) { row in line(row,flat: !search.isEmpty) }
                    }
                }.frame(height: fillsSpace ? nil : 200).frame(maxHeight: fillsSpace ? .infinity : nil)
                if fields.rows.count >= NBTOutline.rowLimit { PanelNote("Showing the first \(NBTOutline.rowLimit.formatted()) fields; use Find or the NBT text for the rest.") }
                if let field = input.field,!field.inline || !fields.rows.contains(where: { $0.path == field.row.path }) { editor(field.row) }
            } else {
                PanelNote(fields.problem)
            }
        }
    }

    @ViewBuilder private func line(_ row: NBTRow,flat: Bool) -> some View {
        if let field = input.field,field.inline,field.row.path == row.path,row.editable {
            VStack(alignment: .leading,spacing: 4) {
                HStack {
                    Text(flat ? row.pathText : row.label).lineLimit(1)
                    Spacer(minLength: 8)
                    valueEditor(row).frame(maxWidth: 420)
                }
                Text(field.feedback.isEmpty ? hint(row)+" · Enter to accept · Esc to cancel" : field.feedback).font(Appearance.note)
            }.padding(4).background(Appearance.highlight)
                .onAppear { valueFocused = true }
                .onExitCommand(perform: cancelInput)
        } else { Button {
            choose(row)
        } label: {
            HStack(spacing: 4) {
                Text(flat ? row.pathText : row.label).lineLimit(1)
                Spacer(minLength: 4)
                Text(row.summary).font(Appearance.note).lineLimit(1).truncationMode(.tail)
            }
            .padding(.leading,flat ? 0 : CGFloat(row.depth-(paths?.filter { row.path.starts(with: $0) }.map(\.count).min() ?? 1))*12).padding(.vertical,2).padding(.trailing,4)
            .background(input.field?.row.path == row.path ? Appearance.highlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverHint(row.pathText+" · "+NBTOutline.typeName(row.tag))
        .accessibilityLabel(row.pathText)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard row.editable else { return }
            choose(row,inline: true); valueFocused = true
        }) }
    }

    @ViewBuilder private func editor(_ row: NBTRow) -> some View {
        let id = input.field?.id,feedback = input.field?.feedback ?? ""
        Text("\(row.pathText) · \(NBTOutline.typeName(row.tag))").font(Appearance.note).lineLimit(2).textSelection(.enabled)
        if row.editable {
            PixelActionGroup {
                valueEditor(row)
                IconActionButton("checkmark",title:"Set field",detail:"Validate this value and update the current draft.") { set(row,id: id) }.disabled(writing != nil)
            }
            PanelNote(feedback.isEmpty ? hint(row) : feedback)
        } else {
            PanelNote("Edit lists, compounds and arrays in the NBT text below.")
        }
    }

    @ViewBuilder private func valueEditor(_ row: NBTRow) -> some View {
        let id = input.field?.id
        let draft = Binding(get: { input.field?.id == id && input.field?.row.path == row.path ? input.field?.draft ?? "" : "" },set: { value in
            guard input.field?.id == id,input.field?.row.path == row.path else { return }
            input.field?.draft = value
        })
        if let rule = player ? NBTFieldRule.player(row.path) : nil,!rule.choices.isEmpty {
            PixelPicker(title: "Value",selection: Binding(get: { draft.wrappedValue },set: { draft.wrappedValue = $0; set(row,id: id) }),values: rule.choices.map(\.value),label: { value in rule.choices.first { $0.value == value }?.label ?? value })
        } else {
            TextField("Value",text: draft).modifier(PixelTextFieldAppearance()).focused($valueFocused).onSubmit { set(row,id: id) }
                .accessibilityLabel(row.pathText).onExitCommand(perform: cancelInput)
        }
    }

    private func hint(_ row: NBTRow) -> String {
        (player ? NBTFieldRule.player(row.path)?.hint : nil) ?? NBTFieldRule.typeHint(row.tag)
    }

    private func choose(_ row: NBTRow,inline: Bool = false) {
        guard fields.source == text,let root,let value = NBTPath(components: row.path).value(in: root) else { return }
        cancelWriting(); valueFocused = false
        input.choose(row,value: value,source: text,inline: inline)
        for depth in 1..<max(1,row.path.count) { expanded.insert(Array(row.path.prefix(depth))) }
    }

    private func set(_ row: NBTRow,id fieldID: UUID?) {
        guard let field = input.field,field.id == fieldID,field.row.path == row.path,field.row.editable,field.source == text,writing == nil else { return }
        let source = text,id = UUID()
        writeID = id
        writing = Task {
            defer { if writeID == id { writing = nil } }
            do {
                guard let updated = try await input.replacing(field,using: fields,player: player),!Task.isCancelled,text == source else { return }
                text = updated
                valueFocused = false
            } catch is CancellationError {}
            catch { if !Task.isCancelled,input.field?.id == field.id { input.field?.feedback = error.localizedDescription } }
        }
    }

    private func cancelWriting() { writeID = UUID(); writing?.cancel(); writing = nil }

    private func cancelInput() { cancelWriting(); valueFocused = false; input.field = nil }

    private func updateSelection() {
        if let root {
            if !focused,let focusPath,let value = NBTPath(components: focusPath).value(in: root) {
                choose(NBTOutline.row(value,path: focusPath)); focused = true
            }
            input.refresh(root,source: text)
        } else { input.field = nil }
    }
}
