import Concurrency
import Document
import Formats
import Foundation
import Observation

@Observable @MainActor package final class NBTSectionSession {
    package init() {}

    package private(set) var sections: [NBTSection] = []
    private var generation: UInt64 = 0

    package func refresh(_ text: String, entities: Bool, worker: WorkPool, roots: NBTRootSession) async {
        generation &+= 1
        let ticket = generation
        do {
            let root = try await roots.read(text, worker: worker)
            let sections = try await worker.runCancellable { check in
                try NBTSections.read(root, entities: entities, check: check)
            }
            guard !Task.isCancelled, generation == ticket else { return }
            self.sections = sections
        } catch { if !Task.isCancelled, generation == ticket { sections = [] } }
    }
}
