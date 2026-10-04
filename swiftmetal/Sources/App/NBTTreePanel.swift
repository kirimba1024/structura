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

    init(text: Binding<String>,expanded: Bool = false) {
        _text = text
        _expandedPanel = State(initialValue: expanded)
    }

    var body: some View {
        DisclosureGroup("Fields…",isExpanded: $expandedPanel) {
            VStack(alignment: .leading,spacing: 6) {
                TextField("Find a field or value",text: $search).textFieldStyle(PixelTextFieldStyle())
                if let root {
                    let rows = search.isEmpty ? NBTOutline.rows(root,expanded: expanded) : NBTOutline.matches(root,text: search)
                    ScrollView {
                        LazyVStack(alignment: .leading,spacing: 0) {
                            ForEach(rows) { row in line(row,flat: !search.isEmpty) }
                        }
                    }.frame(height: 200)
                    if rows.count >= NBTOutline.rowLimit { PanelNote("Showing the first \(NBTOutline.rowLimit.formatted()) fields; use Find or the NBT text for the rest.") }
                    if let chosen { editor(chosen) }
                } else {
                    PanelNote(problem)
                }
            }
        }
        .onAppear(perform: parse)
        .onChange(of: text) { _,_ in parse() }
    }

    private func line(_ row: NBTRow,flat: Bool) -> some View {
        Button {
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
    }

    @ViewBuilder private func editor(_ row: NBTRow) -> some View {
        Text("\(row.pathText) · \(NBTOutline.typeName(row.tag))").font(Appearance.note).lineLimit(2).textSelection(.enabled)
        if row.editable {
            HStack {
                TextField("Value",text: $draft).textFieldStyle(PixelTextFieldStyle()).onSubmit(set)
                Button("Set") { set() }
            }
            PanelNote(feedback.isEmpty ? "The value keeps its NBT type. Set updates the NBT text; Preview NBT shows the change before Apply." : feedback)
        } else {
            PanelNote("Edit lists, compounds and arrays in the NBT text below.")
        }
    }

    private func choose(_ row: NBTRow) {
        chosen = row; feedback = ""
        for depth in 1..<max(1,row.path.count) { expanded.insert(Array(row.path.prefix(depth))) }
        if let root,let value = NBTPath(components: row.path).value(in: root) { draft = NBTOutline.editingText(value) }
    }

    private func set() {
        guard let root,let chosen,chosen.editable else { return }
        do {
            let updated = try NBTOutline.replacing(root,at: chosen.path,text: draft)
            text = try SNBT.encode(updated)
            feedback = "Updated \(chosen.pathText); choose Preview NBT to see it"
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func parse() {
        do {
            root = try SNBT.decode(text)
            if let chosen,let root,let value = NBTPath(components: chosen.path).value(in: root) {
                self.chosen = NBTOutline.row(value,path: chosen.path)
            } else { chosen = nil }
        } catch {
            root = nil; chosen = nil
            problem = text.isEmpty ? "Inspect a block or find creatures to see their fields." : "The NBT text has an error: \(error.localizedDescription)"
        }
    }
}
