import Document
import Editing
import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI
import WorldModel

struct JigsawConnectorPanel: View {
    let session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable private var workspace: JigsawWorkspace

    init(session: DocumentSession, editing: EditingSession) {
        self.session = session
        self.editing = editing
        workspace = session.application.jigsaw
    }

    private var connector: JigsawConnector { workspace.connectorInput ?? JigsawConnector(point: .zero) }
    private var baseline: UInt64? { workspace.connectorPart == session.jigsawPartID ? workspace.connectorRevision : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Connector").font(Appearance.body)
            HStack(spacing: 4) {
                IconActionButton(
                    "eyedropper", title: "Read selected connector",
                    detail: "Read the block at corner A. A regular block starts new connector fields without changing the document."
                ) { readSelected() }
                IconActionButton(
                    "checkmark", title: "Apply connector fields",
                    detail: "Replace this cell with the configured jigsaw block. Immediate accepts one Undo action; Preview waits for Apply."
                ) {
                    if let baseline { session.applyJigsawConnector(connector, baseline: baseline) }
                }.disabled(baseline == nil || editing.busy || editing.documentRevision != baseline)
                IconActionButton("xmark", title: "Discard connector fields", detail: "Discard this form's pending input and leave the part unchanged.") {
                    workspace.discardConnectorInput()
                }.disabled(baseline == nil)
                IconActionButton(
                    "link", title: "Find matching connectors",
                    detail: "Check names and all four horizontal rotations in the selected pool and its fallbacks. Space and terrain are not simulated."
                ) {
                    workspace.checkConnections()
                }.disabled(baseline == nil || workspace.busy)
            }
            if let part = session.application.jigsaw.project?.parts.first(where: { $0.id == session.jigsawPartID }) {
                if workspace.cachedPartRevision != editing.documentRevision { PanelNote("Update part to refresh its stored connectors.") }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(part.connectors) { item in
                            Button("\(item.id) · \(item.name)") {
                                let origin = editing.documentBounds?.lower ?? .zero
                                let point = BlockPosition(x: origin.x + item.point.x, y: origin.y + item.point.y, z: origin.z + item.point.z)
                                editing.select(BlockSelection(point, point))
                                readSelected()
                            }.buttonStyle(PixelButtonStyle(expands: true))
                        }
                    }
                }.frame(height: min(128, CGFloat(part.connectors.count) * 32))
            }
            if baseline != nil {
                Text("\(connector.point.x), \(connector.point.y), \(connector.point.z)").font(Appearance.note)
                PixelPicker(title: "Orientation", selection: input(\.orientation), values: JigsawConnector.orientations, label: { $0 })
                field("Name", text: input(\.name))
                field("Target", text: input(\.target))
                field("Pool", text: input(\.pool))
                PixelPicker(title: "Joint", selection: input(\.joint), values: ["aligned", "rollable"], label: { $0 })
                field("Final state", text: input(\.finalState))
                HStack {
                    Text("Selection priority").font(Appearance.note)
                    PixelIntegerField(
                        "Selection priority", value: input(\.selectionPriority), range: Int(Int32.min)...Int(Int32.max),
                        detail: "Connector processing priority"
                    ).frame(width: 88)
                }
                HStack {
                    Text("Placement priority").font(Appearance.note)
                    PixelIntegerField(
                        "Placement priority", value: input(\.placementPriority), range: Int(Int32.min)...Int(Int32.max), detail: "Piece placement priority"
                    ).frame(width: 88)
                }
                if editing.documentRevision != baseline { PanelNote("The part changed. Read the connector again before applying fields.") }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(workspace.connectionMatches) { match in
                            Button(
                                "\(match.part) · \(match.point.x),\(match.point.y),\(match.point.z) · \(match.quarterTurns.map { String($0*90) + "°" }.joined(separator: ", "))"
                            ) {
                                session.editJigsawPart(match.part, point: match.point)
                            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(workspace.hasPendingInput)
                        }
                    }
                }.frame(height: min(160, CGFloat(workspace.connectionMatches.count) * 32))
            }
        }
    }

    private func readSelected() {
        guard let point = editing.cornerA, !editing.busy else { return }
        guard !workspace.hasPendingInput else {
            workspace.report(WorldError.invalid("Apply or discard the current connector fields first"))
            return
        }
        guard let part = session.jigsawPartID else { return }
        let files = editing.files
        editing.prepareAction("Read jigsaw connector") { document, _ in
            let snapshot = try await document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
            let value = try await files.run {
                guard let state = snapshot.value.state(.zero) else { throw WorldError.invalid("This cell is omitted") }
                return try JigsawConnector(
                    point: point, state: state.name == "minecraft:jigsaw" ? state : BlockState(name: "minecraft:jigsaw", properties: [:]),
                    data: state.name == "minecraft:jigsaw" ? snapshot.value.objects.first?.data : nil)
            }
            return (value, snapshot.revision)
        } receive: { value in
            try workspace.readConnector(value.0, revision: value.1, part: part)
        }
    }

    private func input<T>(_ key: WritableKeyPath<JigsawConnector, T>) -> Binding<T> {
        Binding(get: { connector[keyPath: key] }, set: { workspace.connectorInput?[keyPath: key] = $0 })
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Appearance.note)
            TextField("", text: text).modifier(PixelTextFieldAppearance()).accessibilityLabel(title)
        }
    }
}
