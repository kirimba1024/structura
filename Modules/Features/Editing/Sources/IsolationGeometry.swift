import Assets
import Document
import Meshing
import Rendering
import Voxel
import WorldModel
import Foundation

extension EditingSession {
    package func updateIsolationGeometry() {
        guard !retired,let bounds = isolation,let materials = exportMaterials else {
            isolationWork.cancel(); isolatedTerrain = nil; return
        }
        let document = document,pool = previewPool,show = showIsolation,baseline = isolationBaseline ?? currentView,entity = isolationEntity
        isolationWork.start { [self] ticket in
            do {
                let view = await document.snapshot()
                let changes = Set(view.pages.keys).union(baseline.pages.keys).union(view.entities.keys).union(baseline.entities.keys)
                let addresses = Set(bounds.columns).union(changes)
                var current: [ColumnAddress: ChunkColumn] = [:],previous: [ColumnAddress: ChunkColumn] = [:]
                for address in addresses.sorted() {
                    try Task.checkCancellation()
                    current[address] = try await document.column(address,view: view)
                    if changes.contains(address) { previous[address] = try await document.column(address,view: baseline) }
                }
                let columns = current,old = previous
                let prepared = try await pool.runCancellable { check in
                    var additions = Set<BlockPosition>()
                    for address in changes {
                        try check()
                        let now = columns[address],before = old[address]
                        for y in Set(now?.sections.keys.map { $0 } ?? []).union(before?.sections.keys.map { $0 } ?? []) {
                            let page = now?.sections[y],prior = before?.sections[y]
                            guard page != prior else { continue }
                            for index in 0..<4096 {
                                let state = page.map { $0.palette[Int($0.indices[index])] } ?? .air
                                let original = prior.map { $0.palette[Int($0.indices[index])] } ?? .air
                                guard state != original else { continue }
                                let point = BlockPosition(x: address.x*16+(index & 15),y: y*16+(index >> 8),z: address.z*16+(index >> 4 & 15))
                                if !bounds.contains(point) { additions.insert(point) }
                            }
                        }
                        for entity in now?.entities ?? [] where before?.entities.contains(entity) != true {
                            if let point = try? BlockPosition.containing(entity.position),!bounds.contains(point) { additions.insert(point) }
                        }
                    }
                    let mask = IsolationMask(source: bounds,additions: additions,entity: entity)
                    let visible = try columns.mapValues { try mask.column($0,check: check) }
                    var packets: [TerrainPacket] = [],faces = 0
                    for address in visible.keys.sorted() {
                        try check()
                        let column = visible[address]!,neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { a in visible[a].map { (a,$0) } })
                        var packet = try TerrainMesher.build(column,neighbors: neighbors,materials: materials,check: check)
                        if let objects = materials.objects { packet = try ObjectMesher(library: objects,materials: materials).attach(to: packet,column: column,check: check) }
                        faces += packet.opaque.count+packet.translucent.count+packet.overlays.count+packet.objects.count
                        guard faces <= SelectionModel.faceLimit else { throw WorldError.invalid("Isolate supports up to \(SelectionModel.faceLimit.formatted()) faces; select a smaller volume") }
                        packets.append(packet)
                    }
                    return (packets,mask)
                }
                guard isolationWork.accepts(ticket),isolation == bounds,await document.revision == view.revision else { return }
                let ready = try await show(prepared.0)
                guard isolationWork.accepts(ticket),isolation == bounds,await document.revision == view.revision else { return }
                isolationMask = prepared.1; isolatedTerrain = ready
            } catch is CancellationError {}
            catch { if isolationWork.accepts(ticket) { isolatedTerrain = nil; fail(error) } }
        }
    }
}
