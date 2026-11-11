import Meshing
import Synchronization

final class EditorSceneResources: Sendable {
    private struct Preview {
        weak var reference: PreparedPreview.Resource?
        let render: RenderPreview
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
        let render = state.withLock { value in
            value.prune()
            return ready.flatMap { value.previews[$0.identity]?.render }
        }
        guard let ready, let render, let placement = ready.placement else { return render }
        return RenderPlacementBody(render, size: placement.size).placed(at: ready.origin, remeshColumns: placement.remeshColumns)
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
