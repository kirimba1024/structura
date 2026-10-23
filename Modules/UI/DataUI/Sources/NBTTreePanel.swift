import PixelUI
import Meshing
import Document
import Concurrency
import WorldModel
import SwiftUI

package struct NBTTreePanel: View {
    @Binding  package var text: String
    @State private var fields: NBTFieldSession
    @State private var writing: Task<Void,Never>?
    @State private var writeID = UUID()
    @State private var expanded = Set<[NBTPath.Component]>()
    @State private var search = ""
    @State private var chosen: NBTRow?
    @State private var draft = ""
    @State private var feedback = ""
    @State private var expandedPanel: Bool
    package let fillsSpace: Bool
    package let showsHeader: Bool
    package let focusPath: [NBTPath.Component]?
    @State private var focused = false
    @State private var inlinePath: [NBTPath.Component]?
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

    package init(text: Binding<String>,expanded: Bool = false,fillsSpace: Bool = false,showsHeader: Bool = true,focusPath: [NBTPath.Component]? = nil,player: Bool = false,paths: [[NBTPath.Component]]? = nil,worker: WorkPool) {
        _text = text
        _fields = State(initialValue: NBTFieldSession(worker: worker))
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
                DisclosureGroup(paths == nil ? "All fields…" : "Section fields…",isExpanded: $expandedPanel) { content }
            } else { content }
        }
        .task(id: Request(text: text,expanded: expanded,search: search,paths: paths)) {
            await fields.refresh(text,expanded: expanded,search: search,paths: paths)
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
                if let chosen,inlinePath == nil { editor(chosen) }
            } else {
                PanelNote(fields.problem)
            }
        }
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
                .onExitCommand { valueFocused = false; inlinePath = nil; chosen = nil; feedback = "" }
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
            .padding(.leading,flat ? 0 : CGFloat(row.depth-(paths?.filter { row.path.starts(with: $0) }.map(\.count).min() ?? 1))*12).padding(.vertical,2).padding(.trailing,4)
            .background(chosen?.path == row.path ? Appearance.highlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverHint(row.pathText+" · "+NBTOutline.typeName(row.tag))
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
                IconActionButton("checkmark",title:"Set",detail:"Validate and update this typed NBT field in the current draft. Unrelated fields and types stay unchanged.") { set() }.disabled(writing != nil)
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
        guard root != nil,let chosen,chosen.editable,writing == nil else { return }
        let source = text,value = draft,id = UUID()
        writeID = id
        writing = Task {
            defer { if writeID == id { writing = nil } }
            do {
                let updated = try await fields.replacing(source,at: chosen.path,with: value,player: player)
                guard !Task.isCancelled,text == source,self.chosen?.path == chosen.path else { return }
                text = updated
                feedback = player ? "Updated \(chosen.pathText); Save player accepts it" : "Updated \(chosen.pathText); Preview NBT shows it"
                inlinePath = nil; valueFocused = false
            } catch is CancellationError {}
            catch { if !Task.isCancelled { feedback = error.localizedDescription } }
        }
    }

    private func cancelWriting() { writeID = UUID(); writing?.cancel(); writing = nil }

    private func updateSelection() {
        if let root {
            if !focused,let focusPath,let value = NBTPath(components: focusPath).value(in: root) {
                choose(NBTOutline.row(value,path: focusPath)); focused = true
            }
            if let chosen,let value = NBTPath(components: chosen.path).value(in: root) {
                self.chosen = NBTOutline.row(value,path: chosen.path)
                draft = NBTOutline.editingText(value)
            } else { chosen = nil }
        } else { chosen = nil }
    }
}
