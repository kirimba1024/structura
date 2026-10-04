import Foundation
import Combine

@MainActor final class SceneInspection: ObservableObject {
    @Published private(set) var label = ""
    private(set) var name = ""
    private(set) var entity: WorldEntity?
    private(set) var shape: EntityShape?
    private(set) var block: BlockPosition?
    private(set) var outline: OutlineBox?
    let preview = CursorPreview()
    private var materials: MaterialLibrary?
    private var document: WorldDocument?
    private var pendingRay: BlockRay?
    private let work = LatestTask()

    func connect(_ document: WorldDocument?,materials: MaterialLibrary? = nil) {
        clear()
        preview.reset()
        self.document = document
        self.materials = materials
    }

    func update(_ ray: BlockRay?) {
        guard let ray,let document else { clear(); return }
        pendingRay = ray
        guard !work.running else { return }
        work.start { [self] ticket in
            while let ray = pendingRay,work.accepts(ticket) {
                pendingRay = nil
                let revision = await document.status().revision
                let target = try? await ray.target { try await document.column($0) }
                var targetShape: EntityShape?
                if case .entity(let entity) = target { targetShape = try? await ray.entityShape?(entity) }
                var column: ChunkColumn?
                if case .block(let hit) = target { column = try? await document.column(hit.position.column) }
                let currentRevision = await document.status().revision
                guard work.accepts(ticket) else { return }
                guard pendingRay == nil else { continue }
                guard currentRevision == revision else { pendingRay = ray; continue }
                switch target {
                case .entity(let entity):
                    self.entity = entity
                    shape = targetShape
                    name = ObjectNames.label(entity)
                    block = nil
                    outline = EntityBounds.box(entity).map { OutlineBox(lower: $0.lower,upper: $0.upper) }
                    if let materials,let p = try? EntityTree.block(entity.data) {
                        preview.update(SelectionRequest(selection: BlockSelection(p,p),entity: entity),revision: revision,document: document,materials: materials)
                    }
                    let p = entity.position
                    let text = String(format: "Pointing at %@ · %.1f, %.1f, %.1f",ObjectNames.label(entity),p.x,p.y,p.z)
                    if label != text { label = text }
                case .block(let hit):
                    entity = nil; shape = nil
                    let p = hit.position
                    if let state = column?.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) {
                        block = p; outline = OutlineBox(BlockSelection(p,p))
                        name = ObjectNames.display(state.name)
                        if let materials { preview.update(SelectionRequest(selection: BlockSelection(p,p)),revision: revision,document: document,materials: materials) }
                        let text = "Pointing at \(ObjectNames.display(state.name)) · \(p.x), \(p.y), \(p.z)"
                        if label != text { label = text }
                    } else { clearTarget() }
                case nil: clearTarget()
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func clear() {
        work.cancel()
        pendingRay = nil
        clearTarget()
    }

    func waitUntilIdle() async { await work.wait(); await preview.waitUntilIdle() }

    private func clearTarget() {
        preview.clear()
        block = nil; outline = nil; entity = nil; shape = nil; name = ""
        if !label.isEmpty { label = "" }
    }
}
