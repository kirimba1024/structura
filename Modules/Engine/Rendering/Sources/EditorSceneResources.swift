import Meshing
import Synchronization
import WorldModel

final class EditorSceneResources: Sendable {
    private struct Preview {
        weak var reference: PreparedPreview.Resource?
        let render: RenderPreview
        var placed: (origin: BlockPosition, placement: PreparedPreview.Placement, render: RenderPreview)?
    }
    private struct Isolation {
        weak var reference: PreparedIsolation?
        let render: IsolatedTerrain
    }
    private struct State {
        var previews: [ObjectIdentifier: Preview] = [:]
        var isolations: [ObjectIdentifier: Isolation] = [:]

        mutating func prune() {
            for (key, value) in previews where value.reference == nil { previews.removeValue(forKey: key) }
            for (key, value) in isolations where value.reference == nil { isolations.removeValue(forKey: key) }
        }
    }
    private let state = Mutex(State())

    func store(_ render: RenderPreview) -> PreparedPreview {
        let ready = PreparedPreview(origin: render.origin)
        state.withLock {
            $0.prune()
            $0.previews[ready.identity] = Preview(reference: ready.resource, render: render)
        }
        return ready
    }

    func store(_ render: IsolatedTerrain) -> PreparedIsolation {
        let ready = PreparedIsolation(byteCount: render.byteCount, hasAnimatedEntities: render.hasAnimatedEntities)
        state.withLock {
            $0.prune()
            $0.isolations[ObjectIdentifier(ready)] = Isolation(reference: ready, render: render)
        }
        return ready
    }

    func preview(_ ready: PreparedPreview?) -> RenderPreview? {
        state.withLock { value in
            value.prune()
            guard let ready, var preview = value.previews[ready.identity] else { return nil }
            guard let placement = ready.placement else { return preview.render }
            if let placed = preview.placed, placed.origin == ready.origin, placed.placement == placement { return placed.render }
            let render = RenderPlacementBody(preview.render, size: placement.size).placed(
                at: ready.origin, remeshColumns: placement.remeshColumns, masksTerrain: placement.masksTerrain)
            preview.placed = (ready.origin, placement, render)
            value.previews[ready.identity] = preview
            return render
        }
    }

    func isolation(_ ready: PreparedIsolation?) -> IsolatedTerrain? {
        state.withLock { value in
            value.prune()
            return ready.flatMap { value.isolations[ObjectIdentifier($0)]?.render }
        }
    }

    func reset() {
        state.withLock { $0 = State() }
    }
}
