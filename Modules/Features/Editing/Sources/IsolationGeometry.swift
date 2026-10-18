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
        let document = document,pool = previewPool,show = showIsolation
        isolationWork.start { [self] ticket in
            do {
                let captured = try await document.readSelection(SelectionRequest(selection: bounds))
                var originals: [ColumnAddress: ChunkColumn] = [:]
                for address in bounds.columns { originals[address] = try await document.column(address) }
                let source = originals
                let packets = try await pool.runCancellable { check in
                    try check()
                    var columns = try ClipboardColumns.build(captured.value,at: bounds.lower)
                    for address in columns.keys {
                        columns[address]?.light = source[address]?.light
                        columns[address]?.biomes = source[address]?.biomes
                    }
                    var packets: [TerrainPacket] = [],faces = 0
                    for address in columns.keys.sorted() {
                        try check()
                        let column = columns[address]!,neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { a in columns[a].map { (a,$0) } })
                        var packet = try TerrainMesher.build(column,neighbors: neighbors,materials: materials,check: check)
                        if let objects = materials.objects { packet = try ObjectMesher(library: objects,materials: materials).attach(to: packet,column: column,check: check) }
                        faces += packet.opaque.count+packet.translucent.count+packet.overlays.count+packet.objects.count
                        guard faces <= SelectionModel.faceLimit else { throw WorldError.invalid("Isolate supports up to \(SelectionModel.faceLimit.formatted()) faces; select a smaller volume") }
                        packets.append(packet)
                    }
                    return packets
                }
                guard isolationWork.accepts(ticket),isolation == bounds,await document.revision == captured.revision else { return }
                let ready = try await show(packets)
                guard isolationWork.accepts(ticket),isolation == bounds,await document.revision == captured.revision else { return }
                isolatedTerrain = ready
            } catch is CancellationError {}
            catch { if isolationWork.accepts(ticket) { isolatedTerrain = nil; fail(error) } }
        }
    }
}
