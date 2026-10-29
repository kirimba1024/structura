import Document
import Editing
import JigsawCore
import Voxel
import WorldModel

extension DocumentSession {
    func chooseJigsawTool(_ tool: PointerTool) {
        guard canChangeEditorMode, editsJigsawPart, let editing else { return }
        freezePointerInput()
        _ = cancelGhost()
        editing.choosePointerTool(tool, keepingSelection: true)
        showWorkspace(.scene(tool))
        startSelecting()
    }

    func activateJigsawGraphItem(_ id: String) {
        let workspace = application.jigsaw
        guard workspace.graphRevision == workspace.revision, let graph = workspace.graph, !workspace.busy, !application.jigsawCommandBusy else { return }
        guard !workspace.hasPendingInput else {
            workspace.report(WorldError.invalid("Apply or discard pending jigsaw fields before selecting another graph item"))
            return
        }
        if let node = graph.nodes.first(where: { $0.id == id }) {
            switch node.kind {
            case .part:
                runJigsawCommand {
                    try await self.editJigsawPartNow(node.resource)
                    guard self.applicationRoot.jigsawDocument?.jigsawPartID == node.resource else { return }
                    workspace.graphSelection = id
                    workspace.graphExpanded = false
                }
            case .pool:
                workspace.graphSelection = id
                workspace.selectedPool = node.resource
                workspace.selectedElement = nil
                workspace.section = .pools
            case .missingPart, .missingPool, .ending:
                workspace.graphSelection = id
                workspace.section = .checks
                workspace.checkProject()
            }
        } else if let edge = graph.edges.first(where: { $0.id == id }) {
            if let point = edge.point, let part = edge.part {
                runJigsawCommand {
                    try await self.editJigsawPartNow(part)
                    guard let child = self.applicationRoot.jigsawDocument, child.jigsawPartID == part, let editing = child.editing else { return }
                    let origin = editing.documentBounds?.lower ?? .zero
                    let local = BlockPosition(x: origin.x + point.x, y: origin.y + point.y, z: origin.z + point.z)
                    editing.select(BlockSelection(local, local))
                    child.readJigsawConnector(at: local)
                    await editing.waitForAction()
                    guard workspace.connectorPart == part, workspace.connectorInput?.point == local else { return }
                    workspace.graphSelection = id
                    workspace.graphExpanded = false
                    workspace.checkConnections()
                }
            } else {
                workspace.graphSelection = id
                workspace.section = .pools
                workspace.selectedPool = edge.pool
                workspace.selectedElement = edge.element
            }
        }
    }

    func readJigsawConnector(at point: BlockPosition) {
        let workspace = application.jigsaw
        guard let editing, let part = jigsawPartID, !editing.busy else { return }
        guard !workspace.hasPendingInput else {
            workspace.report(WorldError.invalid("Apply or discard the current connector fields first"))
            return
        }
        let files = editing.files
        let project = workspace.identifier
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
            guard workspace.identifier == project else { throw CancellationError() }
            try workspace.readConnector(value.0, revision: value.1, part: part)
        }
    }
}
