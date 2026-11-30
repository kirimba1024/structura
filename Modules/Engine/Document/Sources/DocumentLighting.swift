import Foundation
import Voxel
import WorldModel

extension WorldDocument {
    func prepareLighting(
        _ command: DocumentCommand, snapshot: DocumentView, available: [ColumnAddress: DocumentSource], operation: UUID?
    ) async throws -> (command: DocumentCommand, sources: [ColumnAddress: DocumentSource]) {
        let changed = try await compute.runCancellable { check in
            var masks: [ColumnAddress: [Int: Data]] = [:]
            for page in command.pages {
                try check()
                guard let source = available[page.address.column] else { throw WorldError.invalid("Local lighting source is unavailable") }
                let before = snapshot.column(source.column)
                guard before.light != nil, let mask = page.after.page.differences(from: before.sections[page.address.y]) else { continue }
                masks[page.address.column, default: [:]][page.address.y] = mask
            }
            return masks
        }
        guard !changed.isEmpty else { return (command, available) }
        var sources = available
        let demand = Set(changed.keys.flatMap { [$0] + $0.neighbors })
        for address in demand.subtracting(sources.keys).sorted() {
            try checkPreparation(operation, revision: snapshot.revision)
            guard let value = try await source(address, fullyGeneratedOnly: true) else { continue }
            if let expected = archive.sources[address], expected != value.digest {
                throw WorldError.invalid("The source world changed during local lighting; no blocks were changed")
            }
            sources[address] = value
        }
        try checkPreparation(operation, revision: snapshot.revision)
        let inputs = sources
        let height = worldHeight
        let result = try await compute.runCancellable { check in
            var after = snapshot
            after.created.merge(command.created ?? [:]) { _, new in new }
            for page in command.pages { after.pages[page.address.column, default: [:]][page.address.y] = page.after }
            let beforeColumns = inputs.mapValues { snapshot.column($0.column) }
            let afterColumns = inputs.mapValues { after.column($0.column) }
            let patches = try LightPropagation.calculate(before: beforeColumns, after: afterColumns, changed: changed, height: height, check: check)
            var prepared = command
            prepared.lighting = patches.keys.sorted().map { address in
                let before = snapshot.lighting[address]
                var patch = before?.patch ?? LightPropagation.Patch(sections: beforeColumns[address]?.light ?? [:])
                patch.sections.merge(patches[address]!.sections) { _, new in new }
                patch.issues = Array(Set(patch.issues + patches[address]!.issues)).sorted()
                let sources = Set((before?.sources ?? []) + inputs.keys).sorted()
                return LightChange(column: address, before: before, after: DocumentLightState(patch: patch, sources: sources))
            }
            if prepared.lighting?.isEmpty == true { prepared.lighting = nil }
            return prepared
        }
        try checkPreparation(operation, revision: snapshot.revision)
        return (result, sources)
    }
}
