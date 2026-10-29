import Editing
import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct JigsawPanel: View {
    let session: DocumentSession
    @Bindable var workspace: JigsawWorkspace
    @State private var projectID = "my_structures:main"
    @State private var partID = "my_structures:room"
    @State private var poolID = "my_structures:rooms"
    @State private var processorID = "my_structures:weathering"
    @State private var modResources = false

    init(session: DocumentSession) {
        self.session = session
        workspace = session.application.jigsaw
    }

    private var busy: Bool { workspace.busy || session.application.jigsawCommandBusy || session.editing?.busy == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                if workspace.project != nil { Text(workspace.hasPendingInput ? "Unapplied" : workspace.isDirty ? "Unsaved" : "Saved").font(Appearance.note) }
            }
            HStack(spacing: 4) {
                IconActionButton("doc.badge.plus", title: "New jigsaw project", detail: "Create a project with parts, pools and generation rules.") {
                    workspace.creatingProject = true
                }
                IconActionButton("folder", title: "Open jigsaw project…", detail: "Open a .structurajigsaw file.") { session.openJigsawProject() }
                IconActionButton(
                    "tray.and.arrow.down", title: "Import datapack…",
                    detail: "Choose a worldgen structure JSON in an unpacked 1.21.1 pack. Unknown fields are preserved."
                ) { session.importJigsawPack() }
                IconActionButton(
                    "square.and.arrow.down", title: "Save jigsaw project…", detail: "Save parts, pools and generation settings to the project file."
                ) { session.saveJigsawProject() }
                .disabled(
                    workspace.project == nil || !workspace.isDirty && session.applicationRoot.jigsawDocument?.editing?.hasUnsavedChanges != true
                        || workspace.hasPendingInput)
                IconActionButton("checkmark.circle", title: "Check project", detail: "Validate references and connector data without simulating Minecraft.") {
                    workspace.checkProject()
                }.disabled(workspace.project == nil)
                IconActionButton("arrow.uturn.backward", title: "Undo project change", detail: "Undo project settings. Scene edits use document Undo.") {
                    workspace.undo()
                }.disabled(!workspace.canUndo)
                IconActionButton("arrow.uturn.forward", title: "Redo project change", detail: "Redo project settings.") { workspace.redo() }.disabled(
                    !workspace.canRedo)
                PanelHelp("Create or open a project, then capture the source selection or import a template. Parts, pools, processors and generation settings belong to this project. Checks are static; Minecraft testing is a separate step.")
            }.disabled(busy)
            if workspace.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(workspace.message).font(Appearance.note).lineLimit(2)
                    Spacer(minLength: 0)
                    IconActionButton("stop", title: "Stop operation", detail: "Cancel preparation or Minecraft. Accepted file writes finish first.") {
                        workspace.cancel()
                    }.disabled(workspace.writing)
                }
            }
            if !workspace.error.isEmpty { PanelNote(workspace.error).foregroundStyle(.red).textSelection(.enabled) }
            HStack(spacing: 4) {
                ForEach(JigsawSection.allCases, id: \.self) { item in
                    IconActionButton(
                        symbol(item), title: item.rawValue, detail: "Show jigsaw " + item.rawValue.lowercased(), selected: workspace.section == item
                    ) {
                        workspace.section = item
                    }
                }
            }
            if session.editsJigsawPart, let editing = session.editing {
                HStack(spacing: 4) {
                    ForEach(PointerTool.allCases, id: \.self) { tool in
                        IconActionButton(tool == .select ? "cursorarrow" : tool == .paint ? "paintbrush" : "eraser",
                                         title: tool == .select ? "Select in part" : tool == .paint ? "Build in part" : "Erase in part",
                                         detail: "Edit only this jigsaw part. The source document stays unchanged.", selected: session.selectedPointerTool == tool) { session.chooseJigsawTool(tool) }
                    }
                    IconActionButton("camera.viewfinder", title: "Fit part · F", detail: "Frame this part or its selected connector in the 3D room.") { session.frameSelection() }
                    IconActionButton("arrow.uturn.backward", title: "Undo part edit", detail: "Undo the last accepted edit in this part.", enabled: EditorCommand.undo.enabled(in: session)) { EditorCommand.undo.perform(in: session) }
                    IconActionButton("arrow.uturn.forward", title: "Redo part edit", detail: "Restore this part's undone edit.", enabled: EditorCommand.redo.enabled(in: session)) { EditorCommand.redo.perform(in: session) }
                    Spacer(minLength: 0)
                    ApplyModeToggle(editing: editing, session: session, includesApply: false)
                    ApplyModeToggle(editing: editing, session: session).apply
                    IconActionButton("xmark", hint: EditorCommand.cancel.hint(in: session), disabledReason: EditorCommand.cancel.disabledReason(in: session)) { EditorCommand.cancel.perform(in: session) }
                }
                if session.selectedPointerTool != .select { PointerTools(editing: editing, session: session) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if workspace.creatingProject || workspace.project == nil {
                        field("New project ID", text: $projectID)
                        HStack(spacing: 4) {
                            IconActionButton("checkmark", title: "Create empty project", detail: "Create a new project with this resource ID.") { session.newJigsawProject(id: projectID) }.disabled(busy)
                            IconActionButton("rectangle.3.group", title: "Create five-room example", detail: "Start with five connected rooms, two pools and an empty ending.") { session.newJigsawProject(id: projectID, example: true) }.disabled(busy)
                        }
                        if workspace.project != nil {
                            IconActionButton("xmark", title: "Keep current project", detail: "Cancel this new-project form.") { workspace.creatingProject = false }
                        }
                    } else if let project = workspace.project {
                        Text(project.id).font(Appearance.body).textSelection(.enabled)
                        switch workspace.section {
                        case .parts: parts(project)
                        case .pools: pools(project)
                        case .generation: generationFields(project)
                        case .processors: processorFields(project)
                        case .checks: checks
                        case .test: JigsawTestPanel(session: session)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if workspace.project != nil {
                PixelPicker(title: "Export target", selection: $modResources, values: [false, true], label: { $0 ? "Mod resources" : "Datapack" })
                HStack {
                    IconActionButton(
                        "square.and.arrow.up", title: "Export jigsaw pack…",
                        detail: "Create a new folder with Minecraft 1.21.1 data. Existing folders are kept."
                    ) { session.exportJigsaw(modResources: modResources) }.disabled(busy || workspace.hasPendingInput)
                    Text(workspace.message).font(Appearance.note).lineLimit(3).textSelection(.enabled)
                }
            }
        }.font(Appearance.body).padding(8).background(Appearance.paper)
            .onChange(of: workspace.identifier, initial: true) { _, _ in
                workspace.creatingProject = false
                projectID = workspace.project?.id ?? "my_structures:main"
                let namespace = projectID.split(separator: ":").first.map(String.init) ?? "my_structures"
                partID = namespace + ":room"
                poolID = namespace + ":rooms"
                processorID = namespace + ":weathering"
            }
    }

    private func parts(_ project: JigsawProject) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            field("Part ID", text: $partID)
            HStack(spacing: 4) {
                IconActionButton("plus", title: "Capture selection as a part", detail: "Copy this cuboid into the project and edit its independent template.") {
                    session.captureJigsawSelection(id: partID)
                }.disabled(busy)
                IconActionButton(
                    "square.and.arrow.down.on.square", title: "Import structure template…",
                    detail: "Import a native Java 1.21.1 NBT template with its original fields."
                ) { session.importJigsawPart(id: partID) }.disabled(busy)
                IconActionButton("arrow.clockwise", title: "Update current part", detail: "Capture accepted edits from the project part being edited.") {
                    session.updateJigsawPart()
                }.disabled(busy || !session.editsJigsawPart)
                IconActionButton("pencil", title: "Edit selected part", detail: "Open the stored template, protecting changes in the previous editor.") {
                    if let id = workspace.selectedPart { session.editJigsawPart(id) }
                }.disabled(busy || workspace.selectedPart == nil)
            }
            ScrollViewReader { proxy in
                rows(project.parts.count) {
                    ForEach(project.parts) { part in
                        Button {
                            session.editJigsawPart(part.id)
                        } label: {
                            HStack {
                                Text(part.id).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(part.connectorCount)").font(Appearance.note)
                            }
                        }.buttonStyle(PixelButtonStyle(expands: true, selected: workspace.selectedPart == part.id))
                            .help("\(part.dimensions.map(String.init).joined(separator: " × ")) blocks · \(part.connectors.count) connectors")
                    }
                }.onChange(of: workspace.selectedPart, initial: true) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
            }
            if session.editsJigsawPart, let editing = session.editing { JigsawConnectorPanel(session: session, editing: editing) }
        }
    }

    private func pools(_ project: JigsawProject) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            field("New pool ID", text: $poolID)
            IconActionButton("plus", title: "Add pool", detail: "Create a pool with an explicit empty ending. Project Undo restores changes.") {
                do {
                    let id = try JigsawID.canonical(poolID)
                    guard !project.pools.contains(where: { $0.id == id }) else { throw WorldError.invalid("This pool ID already exists") }
                    var value = project
                    value.pools.append(JigsawPool(id: id, elements: [JigsawPoolElement(template: nil)]))
                    workspace.update(value, label: "Added pool " + id)
                    workspace.selectedPool = id
                } catch { workspace.report(error) }
            }
            rows(project.pools.count) {
                ForEach(project.pools) { pool in
                    Button(pool.id) {
                        workspace.selectedPool = pool.id
                        workspace.selectedElement = nil
                    }.buttonStyle(PixelButtonStyle(expands: true, selected: workspace.selectedPool == pool.id))
                }
            }
            if let pool = project.pools.first(where: { $0.id == workspace.selectedPool }) {
                field("Fallback", text: poolField(pool.id, \.fallback))
                rows(pool.elements.count) {
                    ForEach(pool.elements) { element in
                        Button("\(element.weight) × \(element.opaque == nil ? element.template ?? "Empty" : "Imported element")") {
                            workspace.selectedElement = element.id
                        }
                        .buttonStyle(PixelButtonStyle(expands: true, selected: workspace.selectedElement == element.id))
                    }
                }
                HStack(spacing: 4) {
                    IconActionButton("plus", title: "Add pool element", detail: "Add a weighted template, then edit it below.") {
                        var updated = pool
                        let element = JigsawPoolElement(template: project.parts.first?.id)
                        updated.elements.append(element)
                        storePool(updated)
                        workspace.selectedElement = element.id
                    }
                    IconActionButton("trash", title: "Remove pool element", detail: "Remove the selected weighted element. Project Undo restores it.") {
                        var updated = pool
                        updated.elements.removeAll { $0.id == workspace.selectedElement }
                        storePool(updated)
                        workspace.selectedElement = nil
                    }.disabled(workspace.selectedElement == nil)
                }
                if let element = pool.elements.first(where: { $0.id == workspace.selectedElement }) {
                    if element.opaque != nil {
                        PanelNote("This imported element is preserved unchanged. Editing this type requires a matching editor profile.")
                    } else {
                        PixelPicker(
                            title: "Template",
                            selection: Binding(get: { element.template ?? "" }, set: { setElement(pool.id, element.id, \.template, $0.isEmpty ? nil : $0) }),
                            values: [""] + project.parts.map(\.id), label: { $0.isEmpty ? "Empty element" : $0 })
                        number("Weight", value: elementField(pool.id, element.id, \.weight), range: 1...150)
                        if element.template != nil {
                            PixelPicker(
                                title: "Projection", selection: elementField(pool.id, element.id, \.projection), values: ["rigid", "terrain_matching"],
                                label: { $0 })
                            if element.processorInline == nil {
                                field("Processors", text: elementField(pool.id, element.id, \.processors))
                            } else {
                                PanelNote("Imported inline processors are preserved in this element.")
                            }
                            Toggle("Legacy air handling", isOn: elementField(pool.id, element.id, \.legacy))
                        }
                    }
                }
            }
        }.disabled(busy)
    }

    private func generationFields(_ project: JigsawProject) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(
                "Natural placement",
                isOn: Binding(get: { workspace.project?.generation.naturalPlacement != false }, set: { generationField(\.naturalPlacement).wrappedValue = $0 }))
            PixelPicker(title: "Start pool", selection: generationField(\.startPool), values: ["minecraft:empty"] + project.pools.map(\.id), label: { $0 })
            field("Start anchor", text: generationField(\.startJigsawName))
            number("Depth", value: generationField(\.depth), range: 0...20)
            number("Maximum distance", value: generationField(\.maximumDistance), range: project.generation.maximumDistanceRange)
            number("Start height", value: generationField(\.startHeight), range: -2032...2031)
            PixelPicker(
                title: "Heightmap", selection: generationField(\.heightmap),
                values: ["", "WORLD_SURFACE_WG", "OCEAN_FLOOR_WG", "WORLD_SURFACE", "OCEAN_FLOOR", "MOTION_BLOCKING", "MOTION_BLOCKING_NO_LEAVES"],
                label: { $0.isEmpty ? "Absolute height" : $0 })
            PixelPicker(
                title: "Terrain adaptation", selection: generationField(\.terrainAdaptation),
                values: ["none", "beard_thin", "beard_box", "bury", "encapsulate"], label: { $0 })
            field("Biome tag", text: generationField(\.biomeTag))
            number("Spacing", value: generationField(\.spacing), range: 1...4096)
            number("Separation", value: generationField(\.separation), range: 0...4095)
            number("Salt", value: generationField(\.salt), range: 0...Int(Int32.max))
            PanelNote("Fields update the project in memory. Save writes the project; project Undo restores settings.")
        }.disabled(busy)
    }

    private func processorFields(_ project: JigsawProject) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            field("New processor ID", text: $processorID)
            IconActionButton("plus", title: "Add processor list", detail: "Create an empty processor list in this project.") {
                workspace.editProcessor(processorID, creating: true)
            }
            .disabled(busy || workspace.hasPendingInput)
            rows(project.processors.count) {
                ForEach(project.processors.keys.sorted(), id: \.self) { id in
                    Button(id) { workspace.editProcessor(id) }.buttonStyle(PixelButtonStyle(expands: true, selected: workspace.processorInputID == id))
                        .disabled(busy || workspace.hasPendingInput)
                }
            }
            if let id = workspace.processorInputID {
                Text(id).font(Appearance.note).textSelection(.enabled)
                TextEditor(text: $workspace.processorInputText).font(Appearance.note).frame(minHeight: 220).scrollContentBackground(.hidden)
                    .background(Appearance.paper).border(Appearance.muted).disabled(busy)
                HStack(spacing: 4) {
                    IconActionButton(
                        "checkmark", title: "Apply processor fields", detail: "Check JSON and accept this list in memory. Save writes the project."
                    ) { workspace.applyProcessor() }
                    .disabled(busy || workspace.processorInputText == workspace.processorOriginalText)
                    IconActionButton("xmark", title: "Discard processor fields", detail: "Discard this form's pending text; accepted project values are kept.")
                    { workspace.discardProcessorInput() }.disabled(busy)
                }
                PanelNote("JSON shape is checked here. Processor behavior needs the matching Minecraft runtime.")
            }
        }
    }

    private var checks: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            PanelHelp("Static checks do not simulate Minecraft. External resources require the matching runtime.")
            ForEach(workspace.findings) { finding in
                VStack(alignment: .leading, spacing: 2) {
                    Text(finding.location).font(Appearance.note)
                    Text(finding.message).foregroundStyle(finding.severity == "error" ? Color.red : Appearance.ink)
                    if let part = finding.part {
                        IconActionButton("scope", title: "Open affected part", detail: "Inspect " + part) { session.editJigsawPart(part, point: finding.point) }
                    }
                }.textSelection(.enabled)
            }
        }
    }

    private func generationField<T>(_ key: WritableKeyPath<JigsawGeneration, T>) -> Binding<T> {
        let fallback = (workspace.project?.generation ?? JigsawGeneration())[keyPath: key]
        return Binding(
            get: { workspace.project?.generation[keyPath: key] ?? fallback },
            set: { value in
                guard var project = workspace.project else { return }
                project.generation[keyPath: key] = value
                workspace.update(project, label: "Changed generation settings", coalescing: "generation." + String(describing: key))
            })
    }

    private func poolField<T>(_ id: String, _ key: WritableKeyPath<JigsawPool, T>) -> Binding<T> {
        let fallback = (workspace.project?.pools.first { $0.id == id } ?? JigsawPool(id: id))[keyPath: key]
        return Binding(
            get: { workspace.project?.pools.first { $0.id == id }?[keyPath: key] ?? fallback },
            set: { value in
                guard var pool = workspace.project?.pools.first(where: { $0.id == id }) else { return }
                pool[keyPath: key] = value
                storePool(pool, coalescing: "pool." + id + String(describing: key))
            })
    }

    private func elementField<T>(_ pool: String, _ id: UUID, _ key: WritableKeyPath<JigsawPoolElement, T>) -> Binding<T> {
        let fallback = (workspace.project?.pools.first { $0.id == pool }?.elements.first { $0.id == id } ?? JigsawPoolElement(template: nil))[keyPath: key]
        return Binding(
            get: { workspace.project?.pools.first { $0.id == pool }?.elements.first { $0.id == id }?[keyPath: key] ?? fallback },
            set: { setElement(pool, id, key, $0) })
    }

    private func setElement<T>(_ poolID: String, _ id: UUID, _ key: WritableKeyPath<JigsawPoolElement, T>, _ value: T) {
        guard var pool = workspace.project?.pools.first(where: { $0.id == poolID }), let index = pool.elements.firstIndex(where: { $0.id == id }) else {
            return
        }
        pool.elements[index][keyPath: key] = value
        storePool(pool, coalescing: "element." + id.uuidString + String(describing: key))
    }

    private func storePool(_ pool: JigsawPool, coalescing key: String? = nil) {
        guard var project = workspace.project, let index = project.pools.firstIndex(where: { $0.id == pool.id }) else { return }
        project.pools[index] = pool
        workspace.update(project, label: "Changed pool " + pool.id, coalescing: key)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(title).foregroundStyle(Appearance.secondaryInk)).modifier(PixelTextFieldAppearance()).accessibilityLabel(title)
            .help(title)
    }

    private func symbol(_ section: JigsawSection) -> String {
        switch section {
        case .parts: "cube"
        case .pools: "square.stack.3d.up"
        case .generation: "tree"
        case .processors: "slider.horizontal.3"
        case .checks: "checkmark.circle"
        case .test: "play"
        }
    }

    private func rows<Content: View>(_ count: Int, @ViewBuilder content: () -> Content) -> some View {
        ScrollView { LazyVStack(alignment: .leading, spacing: 4, content: content) }
            .frame(height: min(160, CGFloat(count) * 32))
    }

    private func number(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(title).font(Appearance.note)
            Spacer(minLength: 4)
            PixelIntegerField(title, value: value, range: range, detail: title + " for Minecraft 1.21.1").frame(width: 88)
        }
    }
}
