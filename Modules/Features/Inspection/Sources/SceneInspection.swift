import Voxel
import Meshing
import Formats
import Assets
import Document
import Diagnostics
import Rendering
import Concurrency
import WorldModel
import Foundation
import Observation

@Observable @MainActor  package final class SceneInspection {
    nonisolated package static let updateInterval = Duration.milliseconds(33)

    package init(waitForUpdate: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: SceneInspection.updateInterval) }) {
        self.waitForUpdate = waitForUpdate
    }

    package private(set) var label = ""
    package private(set) var name = ""
    package private(set) var entity: WorldEntity?
    package private(set) var shape: EntityShape?
    package private(set) var block: BlockPosition?
    package private(set) var outline: OutlineBox?
    package let preview = CursorPreview()
    @ObservationIgnored package weak var issues: (any IssueSink)? { didSet { preview.issues = issues } }
    package var targetChanged: @MainActor (BlockRay.Target?) -> Void = { _ in }
    private var materials: MaterialLibrary?
    private var document: WorldDocument?
    private var pendingRay: BlockRay?
    private var entities = true
    private var placing: Bool?
    private var planeY: Int?
    private let work = LatestTask()
    private let waitForUpdate: @Sendable () async throws -> Void

    package func connect(_ document: WorldDocument?,materials: MaterialLibrary? = nil) {
        clear()
        preview.reset()
        self.document = document
        self.materials = materials
    }

    package func update(_ ray: BlockRay?,entities: Bool = true,placing: Bool? = nil,planeY: Int? = nil) {
        if self.entities != entities || self.placing != placing || self.planeY != planeY { clear(); self.entities = entities; self.placing = placing; self.planeY = planeY }
        guard let ray,let document else { clear(); return }
        pendingRay = ray
        guard !work.running else { return }
        work.start { [self] ticket in
            while let ray = pendingRay,work.accepts(ticket) {
                pendingRay = nil
                do {
                    let result = try await InspectionTarget.read(ray,document: document,entities: entities,placing: placing,planeY: planeY)
                    let currentRevision = await document.revision
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    guard currentRevision == result.revision else { pendingRay = ray; continue }
                    show(result,document: document)
                } catch is CancellationError {
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    clearTarget()
                } catch WorldError.notGenerated {
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    clearTarget()
                    label = "Minecraft has not finished generating this area"
                } catch {
                    guard work.accepts(ticket) else { return }
                    guard pendingRay == nil else { continue }
                    clearTarget()
                    label = "Unable to inspect target: "+error.localizedDescription
                    issues?.report(label,code: "inspection.read",operation: nil)
                }
                try? await waitForUpdate()
            }
        }
    }

    private func show(_ result: InspectionTarget,document: WorldDocument) {
        let revision = result.revision
        switch result.target {
        case .entity(let entity):
            self.entity = entity
            shape = result.shape
            name = ObjectNames.label(entity)
            block = nil
            outline = EntityBounds.box(entity).map { OutlineBox(lower: $0.lower,upper: $0.upper) }
            if let materials,let p = try? EntityTree.block(entity.data) {
                preview.update(SelectionRequest(selection: BlockSelection(p,p),entity: entity),revision: revision,document: document,materials: materials)
            }
            let p = entity.position
            let text = String(format: "Pointing at %@ · %.1f, %.1f, %.1f",ObjectNames.label(entity),p.x,p.y,p.z)
            if label != text { label = text }
            targetChanged(.entity(entity))
        case .block(let hit):
            entity = nil; shape = nil
            let p = hit.position
            if let column = result.column {
                let state = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? .air
                block = p; outline = OutlineBox(BlockSelection(p,p))
                name = ObjectNames.display(state.name)
                if entities,let materials { preview.update(SelectionRequest(selection: BlockSelection(p,p)),revision: revision,document: document,materials: materials) }
                let text = "Pointing at \(ObjectNames.display(state.name)) · \(p.x), \(p.y), \(p.z)"
                if label != text { label = text }
                targetChanged(.block(hit))
            } else { clearTarget() }
        case nil: clearTarget()
        }
    }

    package func clear() {
        work.cancel()
        pendingRay = nil
        clearTarget()
    }

    package func waitUntilIdle() async { await work.wait(); await preview.waitUntilIdle() }

    private func clearTarget() {
        preview.clear()
        block = nil; outline = nil; entity = nil; shape = nil; name = ""
        targetChanged(nil)
        if !label.isEmpty { label = "" }
    }
}
