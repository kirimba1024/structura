import Foundation
import Jigsaw
import JigsawCore
import Meshing
import WorldModel

extension DocumentSession {
    var isJigsawAssembly: Bool { jigsawScene?.projectID == application.jigsaw.identifier }

    func showJigsawAssembly() {
        runJigsawCommand { try await self.showJigsawAssemblyNow() }
    }

    func generateJigsawAssembly(seed: Int64? = nil) {
        runJigsawCommand {
            try await self.application.jigsaw.generateAssembly(seed: seed).value
            try await self.showJigsawAssemblyNow()
        }
    }

    func showJigsawAssemblyNow() async throws {
        try Task.checkCancellation()
        let workspace = application.jigsaw
        let project = workspace.identifier
        let revision = workspace.revision
        guard workspace.project?.assembly != nil else {
            workshop.showJigsaw(from: self)
            return
        }
        let root = applicationRoot
        if let ready = root.jigsawAssemblyDocument, let scene = ready.jigsawScene, scene.projectID == project, scene.revision == revision {
            workshop.showJigsaw(from: self)
            return
        }
        let previous = root.jigsawAssemblyDocument
        let prepared = try await workspace.prepareScene()
        try Task.checkCancellation()
        guard workspace.identifier == project, workspace.revision == revision, !root.closing else { throw CancellationError() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Structura/Assembly.nbt")
        let materials = editing?.exportMaterials ?? root.editing?.exportMaterials ?? previous?.editing?.exportMaterials
        let source = try await workspace.sceneSource(prepared, file: file)
        let child = DocumentSession(
            options: root.options, application: application,
            role: .jigsaw(
                .init(
                    projectID: project, revision: revision, origin: prepared.origin, connections: prepared.connections,
                    seed: workspace.project?.assembly?.customized == true ? nil : workspace.project?.assembly?.seed,
                    details: workspace.variationDetails)))
        child.dialogs.window = root.dialogs.window
        child.open(file, preparedMaterials: materials, preparedStructure: source)
        do {
            await withTaskCancellationHandler {
                await child.waitForOpening()
            } onCancel: {
                Task { @MainActor in child.cancelOpening() }
            }
            try Task.checkCancellation()
            guard child.editing != nil else { throw WorldError.invalid(child.details) }
            guard workspace.identifier == project, workspace.revision == revision, !root.closing else { throw CancellationError() }
            child.sceneViewportSize = root.workshop.activeEditor?.sceneViewportSize ?? sceneViewportSize
            if let previous, let scene = previous.jigsawScene, scene.projectID == project {
                child.camera = previous.camera
                child.camera.position += scene.origin.vector - prepared.origin.vector
            }
            root.jigsawAssemblyDocument = child
            workshop.showJigsaw(from: self)
            child.startSelecting()
            if previous?.jigsawScene?.projectID != project || !child.jigsawFitsView { child.fitJigsawAssembly() }
            await previous?.shutdown()
        } catch {
            await child.shutdown()
            throw error
        }
    }

    private var jigsawFitsView: Bool {
        guard let bounds = editing?.documentBounds else { return false }
        let area = jigsawFramingArea
        let view = CameraSnapshot(
            position: camera.position, forward: camera.forward, aspect: Float(max(1, sceneViewportSize.width) / max(1, sceneViewportSize.height)), inputAt: nil)
        return (0..<8).allSatisfy { index in
            let point = SIMD3(
                index & 1 == 0 ? Double(bounds.lower.x) : Double(bounds.upper.x + 1), index & 2 == 0 ? Double(bounds.lower.y) : Double(bounds.upper.y + 1),
                index & 4 == 0 ? Double(bounds.lower.z) : Double(bounds.upper.z + 1))
            guard let projected = view.project(point) else { return false }
            return area.horizontal.contains(Double(projected.x)) && area.vertical.contains(Double(projected.y))
        }
    }

    private var jigsawFramingArea: (horizontal: ClosedRange<Double>, vertical: ClosedRange<Double>) {
        let height = Double(max(1, sceneViewportSize.height))
        let top = min(80, height * 0.3)
        let bottom = min(48, height * 0.2)
        return (-0.92...0.92, (-1 + 2 * bottom / height)...(1 - 2 * top / height))
    }

    func chooseJigsawView(_ view: JigsawView) {
        guard isJigsawAssembly else { return }
        application.jigsaw.view = view
        switch view {
        case .orbit:
            camera.yaw = 135
            camera.pitch = 20
        case .top:
            camera.yaw = 180
            camera.pitch = 90
        case .isometric:
            camera.yaw = 135
            camera.pitch = 35.26438968
        }
        fitJigsawAssembly()
    }

    func fitJigsawAssembly(part: String? = nil) {
        guard let scene = jigsawScene, scene.projectID == application.jigsaw.identifier, let project = application.jigsaw.project,
            let assembly = project.assembly,
            let bounds = part.flatMap({ id in assembly.instances.first(where: { $0.id == id }).flatMap { assembly.bounds(of: $0, in: project) } })
                ?? (try? assembly.bounds(in: project))
        else { return }
        let local = BlockSelection(bounds.lower - scene.origin, bounds.upper - scene.origin)
        let aspect = Double(max(1, sceneViewportSize.width) / max(1, sceneViewportSize.height))
        let area = jigsawFramingArea
        guard
            let fit = SelectionFraming.fit(
                for: local, forward: SIMD3(camera.forward), aspect: aspect, tangent: Double(CameraSnapshot.tangent),
                horizontal: area.horizontal, vertical: area.vertical)
        else { return }
        camera.position = fit.position
        camera.inputAt = ProcessInfo.processInfo.systemUptime
    }

    func hoverJigsawAssembly(_ ray: BlockRay?) {
        let workspace = application.jigsaw
        guard let scene = jigsawScene, scene.projectID == workspace.identifier, scene.revision == workspace.revision,
            let project = workspace.project, let assembly = project.assembly, let ray
        else {
            workspace.hoveredInstance = nil
            return
        }
        workspace.hoveredInstance = assembly.pick(origin: ray.origin + scene.origin.vector, direction: ray.direction, in: project)
    }

    func pickJigsawAssembly(_ ray: BlockRay) {
        hoverJigsawAssembly(ray)
        application.jigsaw.selectedInstance = application.jigsaw.hoveredInstance
        application.jigsaw.selectedConnection = nil
    }
}
