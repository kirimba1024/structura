import Foundation

extension EditingSession {
    func freezePlacement() {
        guard followsCursor || placementRay != nil || placementTask != nil else { return }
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

extension EditingSession {
    func stamp(_ ray: BlockRay,spaced: Bool = false) {
        guard !busy,preview?.placementOrigins != nil else { return }
        stampRay = (ray,spaced)
        guard stampTask == nil else { return }
        let ticket = stampTicket
        stampReading = true
        stampTask = Task {
            defer {
                if ticket == stampTicket { stampTask = nil; stampReading = false }
            }
            do {
                while let pending = stampRay,!Task.isCancelled {
                    stampRay = nil
                    let hit = try await pending.ray.hit { try await self.document.column($0) }
                    guard ticket == stampTicket,!Task.isCancelled,let hit,let current = preview else { continue }
                    let p = hit.position,n = hit.normal,a = clipboardAnchor
                    let target = BlockPosition(x: p.x+n.x-a.x,y: p.y+n.y-a.y,z: p.z+n.z-a.z)
                    try appendStamp(at: target,spaced: pending.spaced)
                    if current.selection.lower != target { movePreview(to: target) }
                    try await Task.sleep(for: .milliseconds(35))
                }
            } catch is CancellationError {}
            catch { message = error.localizedDescription }
        }
    }

    func appendStamp(at point: BlockPosition,spaced: Bool = false) throws {
        guard var current = preview,let clipboard = current.clipboard,var origins = current.placementOrigins else { return }
        guard !origins.contains(point) else { return }
        if spaced,let previous = origins.last {
            let delta = point.vector-previous.vector
            guard max(abs(delta.x),max(abs(delta.y),abs(delta.z))) >= Double(stampSpacing) else { return }
        }
        guard origins.count < 128 else { throw WorldError.invalid("Apply this batch of 128 copies before adding more") }
        try clipboard.selection(at: point).validateEdit()
        guard clipboard.indices.count <= 4_194_304/(origins.count+1) else { throw WorldError.invalid("Apply this batch before adding more copies; it reaches 4,194,304 cells") }
        origins.append(point)
        let columns = Set(origins.flatMap { clipboard.selection(at: $0).columns })
        guard columns.count <= 64 else { throw WorldError.invalid("Apply this batch before placing copies in more than 64 chunks") }
        current.placementOrigins = origins
        current.selection = clipboard.selection(at: point)
        preview = current
        message = "\(origins.count) copies ready · Apply accepts the batch; Undo reverses it"
    }

    func stopStamping() {
        stampTicket += 1
        stampTask?.cancel(); stampTask = nil; stampRay = nil
        if stampReading { stampReading = false }
    }
}
