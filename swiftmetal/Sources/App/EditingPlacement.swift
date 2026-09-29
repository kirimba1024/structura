import Foundation

extension EditingSession {
    func freezePlacement() {
        followsCursor = false; placementRay = nil
        placementTicket += 1
        placementTask?.cancel(); placementTask = nil
    }

    func trackPlacement(_ ray: BlockRay) {
        guard followsCursor,!busy,preview?.clipboard != nil else { return }
        placementRay = ray
        guard placementTask == nil else { return }
        placementTicket += 1
        let ticket = placementTicket
        placementTask = Task {
            defer { if ticket == placementTicket { placementTask = nil } }
            while let ray = placementRay,followsCursor,!Task.isCancelled {
                placementRay = nil
                do {
                    let hit = try await ray.hit { try await self.document.column($0) }
                    guard followsCursor,!Task.isCancelled,let hit else { continue }
                    let p = hit.position,n = hit.normal,anchor = clipboardAnchor
                    let target = BlockPosition(x: p.x+n.x-anchor.x,y: p.y+n.y-anchor.y,z: p.z+n.z-anchor.z)
                    if preview?.selection.lower != target { movePreview(to: target) }
                } catch is CancellationError { return }
                catch { if followsCursor { message = error.localizedDescription } }
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
    }
}
