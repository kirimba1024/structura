import SwiftUI

struct NBTTreePanel: View {
    @Binding var text: String
    @State private var root: NBT?
    @State private var problem = ""
    @State private var expanded = Set<[NBTPath.Component]>()
    @State private var search = ""
    @State private var chosen: NBTRow?
    @State private var draft = ""
    @State private var feedback = ""
    @State private var expandedPanel: Bool
    let fillsSpace: Bool
    let focusPath: [NBTPath.Component]?
    @State private var focused = false
    @State private var inlinePath: [NBTPath.Component]?
    @FocusState private var valueFocused: Bool
    let player: Bool

    init(text: Binding<String>,expanded: Bool = false,fillsSpace: Bool = false,focusPath: [NBTPath.Component]? = nil,player: Bool = false) {
        _text = text
        _expandedPanel = State(initialValue: expanded)
        self.fillsSpace = fillsSpace
        self.focusPath = focusPath
        self.player = player
    }

    var body: some View {
        DisclosureGroup("Fields…",isExpanded: $expandedPanel) {
            VStack(alignment: .leading,spacing: 6) {
                TextField("Find a field or value",text: $search).modifier(PixelTextFieldAppearance())
                if let root {
                    let rows = search.isEmpty ? NBTOutline.rows(root,expanded: expanded) : NBTOutline.matches(root,text: search)
                    ScrollView {
                        LazyVStack(alignment: .leading,spacing: 0) {
                            ForEach(rows) { row in line(row,flat: !search.isEmpty) }
                        }
                    }.frame(height: fillsSpace ? nil : 200).frame(maxHeight: fillsSpace ? .infinity : nil)
                    if rows.count >= NBTOutline.rowLimit { PanelNote("Showing the first \(NBTOutline.rowLimit.formatted()) fields; use Find or the NBT text for the rest.") }
                    if let chosen,inlinePath == nil { editor(chosen) }
                } else {
                    PanelNote(problem)
                }
            }
        }
        .onAppear(perform: parse)
        .onChange(of: text) { _,_ in parse() }
    }

    @ViewBuilder private func line(_ row: NBTRow,flat: Bool) -> some View {
        if inlinePath == row.path,row.editable {
            VStack(alignment: .leading,spacing: 4) {
                HStack {
                    Text(flat ? row.pathText : row.label).lineLimit(1)
                    Spacer(minLength: 8)
                    valueEditor(row).frame(maxWidth: 420)
                }
                Text(feedback.isEmpty ? hint(row)+" · Enter to accept · Esc to cancel" : feedback).font(Appearance.note)
            }.padding(4).background(Appearance.highlight)
                .onAppear { valueFocused = true }
                .onExitCommand { inlinePath = nil; chosen = nil; feedback = "" }
        } else { Button {
            if row.childCount != nil && !flat {
                if expanded.contains(row.path) { expanded.remove(row.path) } else { expanded.insert(row.path) }
            } else {
                choose(row)
            }
        } label: {
            HStack(spacing: 4) {
                if row.childCount != nil { Text(expanded.contains(row.path) && !flat ? "▾" : "▸").frame(width: 12) }
                else { Spacer().frame(width: 12) }
                Text(flat ? row.pathText : row.label).lineLimit(1)
                Spacer(minLength: 4)
                Text(row.summary).font(Appearance.note).lineLimit(1).truncationMode(.tail)
            }
            .padding(.leading,flat ? 0 : CGFloat(row.depth-1)*12).padding(.vertical,2).padding(.trailing,4)
            .background(chosen?.path == row.path ? Appearance.highlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(row.pathText+" · "+NBTOutline.typeName(row.tag))
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard row.editable else { return }
            choose(row); inlinePath = row.path; valueFocused = true
        }) }
    }

    @ViewBuilder private func editor(_ row: NBTRow) -> some View {
        Text("\(row.pathText) · \(NBTOutline.typeName(row.tag))").font(Appearance.note).lineLimit(2).textSelection(.enabled)
        if row.editable {
            HStack {
                valueEditor(row)
                Button("Set") { set() }
            }
            PanelNote(feedback.isEmpty ? hint(row) : feedback)
        } else {
            PanelNote("Edit lists, compounds and arrays in the NBT text below.")
        }
    }

    @ViewBuilder private func valueEditor(_ row: NBTRow) -> some View {
        if let rule = player ? NBTFieldRule.player(row.path) : nil,!rule.choices.isEmpty {
            Picker("Value",selection: Binding(get: { draft },set: { draft = $0; set() })) {
                ForEach(rule.choices,id: \.value) { choice in Text(choice.label).tag(choice.value) }
            }
        } else {
            TextField("Value",text: $draft).modifier(PixelTextFieldAppearance()).focused($valueFocused).onSubmit(set)
        }
    }

    private func hint(_ row: NBTRow) -> String {
        (player ? NBTFieldRule.player(row.path)?.hint : nil) ?? NBTFieldRule.typeHint(row.tag)
    }

    private func choose(_ row: NBTRow) {
        chosen = row; feedback = ""
        for depth in 1..<max(1,row.path.count) { expanded.insert(Array(row.path.prefix(depth))) }
        if let root,let value = NBTPath(components: row.path).value(in: root) { draft = NBTOutline.editingText(value) }
    }

    private func set() {
        guard let root,let chosen,chosen.editable else { return }
        do {
            if player,let rule = NBTFieldRule.player(chosen.path),let value = NBTPath(components: chosen.path).value(in: root) {
                try rule.validate(NBTOutline.value(draft,like: value))
            }
            let updated = try NBTOutline.replacing(root,at: chosen.path,text: draft)
            text = try SNBT.encode(updated)
            feedback = player ? "Updated \(chosen.pathText); Save player accepts it" : "Updated \(chosen.pathText); Preview NBT shows it"
            inlinePath = nil
            valueFocused = false
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func parse() {
        do {
            root = try SNBT.decode(text)
            if !focused,let focusPath,let root,let value = NBTPath(components: focusPath).value(in: root) {
                choose(NBTOutline.row(value,path: focusPath)); focused = true
            }
            if let chosen,let root,let value = NBTPath(components: chosen.path).value(in: root) {
                self.chosen = NBTOutline.row(value,path: chosen.path)
                draft = NBTOutline.editingText(value)
            } else { chosen = nil }
        } catch {
            root = nil; chosen = nil
            problem = text.isEmpty ? "Inspect a block or find creatures to see their fields." : "The NBT text has an error: \(error.localizedDescription)"
        }
    }
}
