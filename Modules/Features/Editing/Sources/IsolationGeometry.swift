import Assets
import Document
import Foundation
import Meshing
import Voxel
import WorldModel

extension EditingSession {
    package func updateIsolationGeometry(retry: Bool = true) {
        guard !retired, let bounds = isolation, let materials = exportMaterials else {
            isolationWork.cancel()
            isolationPresentation = nil
            isolationGeometry = nil
            return
        }
        let document = document
        let pool = previewPool
        let show = showIsolation
        let entity = isolationEntity
        let cached = isolationGeometry
        isolationWork.start { [self] ticket in
            var expectedRevision: UInt64?
            do {
                let view = await document.snapshot()
                expectedRevision = view.revision
                guard isolationWork.accepts(ticket), isolation == bounds else { return }
                let baseline = isolationBaseline ?? view
                isolationBaseline = baseline
                let candidates = Set(view.pages.keys).union(baseline.pages.keys).union(view.entities.keys).union(baseline.entities.keys).union(
                    view.created.keys
                ).union(baseline.created.keys)
                let changes = Set(candidates.filter { view.digests[$0] != baseline.digests[$0] || (view.created[$0] != nil) != (baseline.created[$0] != nil) })
                let addresses = Set(bounds.columns).union(changes)
                var current: [ColumnAddress: ChunkColumn] = [:]
                var previous: [ColumnAddress: ChunkColumn] = [:]
                var versions: [ColumnAddress: IsolationMesher.Version] = [:]
                for address in addresses.sorted() {
                    try Task.checkCancellation()
                    let source = try await document.source(address)
                    let column = source.map { view.column($0.column) }
                    if entity == nil {
                        guard let column, column.isFullyGenerated else {
                            throw WorldError.invalid(
                                "Isolate needs a fully available chunk at \(address.x), \(address.z). Select a smaller region or reopen the world")
                        }
                    }
                    current[address] = column
                    if let source { versions[address] = .init(source: source.digest, document: view.version(at: address)) }
                    if changes.contains(address) {
                        let before = try await document.column(address, view: baseline)
                        guard entity != nil || before != nil || view.created[address] != nil else {
                            throw WorldError.invalid("The isolated region's original chunk is unavailable")
                        }
                        previous[address] = before
                    }
                }
                let columns = current
                let old = previous
                let identities = versions
                let prepared = try await pool.runCancellable { check in
                    try IsolationMesher.prepare(
                        in: bounds, entity: entity, changes: changes, columns: columns, previous: old, materials: materials,
                        faceLimit: SelectionModel.faceLimit, versions: identities, reusing: cached, check: check)
                }
                guard await document.revision == view.revision,
                    isolationWork.accepts(ticket), isolation == bounds, exportMaterials?.identity == materials.identity
                else { return }
                let ready = try await show(prepared.packets)
                guard await document.revision == view.revision,
                    isolationWork.accepts(ticket), isolation == bounds, exportMaterials?.identity == materials.identity
                else { return }
                isolationGeometry = prepared.isReusable ? prepared : nil
                isolationMask = prepared.mask
                if let ready {
                    isolationPresentation = (ready, view.revision)
                    if let acceptedIsolationStroke, view.revision >= acceptedIsolationStroke.revision { self.acceptedIsolationStroke = nil }
                }
            } catch is CancellationError {
                guard let expectedRevision, await document.revision == expectedRevision,
                    isolationWork.accepts(ticket), isolation == bounds, exportMaterials?.identity == materials.identity
                else { return }
                if retry {
                    updateIsolationGeometry(retry: false)
                } else {
                    isolationGeometry = nil
                    fail(WorldError.invalid("The isolated view could not read a stable source. Return to the world and isolate again"))
                }
            } catch {
                guard let expectedRevision, await document.revision == expectedRevision,
                    isolationWork.accepts(ticket), isolation == bounds, exportMaterials?.identity == materials.identity
                else { return }
                isolationGeometry = nil
                fail(error)
            }
        }
    }
}
