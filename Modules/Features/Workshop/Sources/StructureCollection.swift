import Assets
import Concurrency
import Foundation
import Observation
import WorldModel

@Observable @MainActor package final class StructureCollection {
    package typealias PreviewLoader = @Sendable (CollectionEntry, MaterialLibrary, @Sendable () throws -> Void) throws -> CollectionThumbnail
    package static let pageSize = 60
    package static let imageLimit = 64
    package private(set) var listing: CollectionListing?
    package private(set) var requestedFolder: URL?
    package private(set) var matches: [CollectionEntry] = []
    package private(set) var notes: [String: CollectionNote] = [:]
    package private(set) var previews: [String: CollectionThumbnail] = [:]
    package private(set) var loading = false
    package private(set) var saving = false
    package private(set) var failure = ""
    package private(set) var notesFailure = ""
    package private(set) var inFlight: String?
    package private(set) var revision = UUID()
    package private(set) var pageIndex = 0
    package var query = "" { didSet { if query != oldValue { refilter() } } }
    package var filter = CollectionFilter.all { didSet { if filter != oldValue { refilter() } } }
    package var format = "" { didSet { if format != oldValue { refilter() } } }
    package var order = CollectionOrder.name { didSet { if order != oldValue { refilter() } } }
    private let store: CollectionNotesStore
    private let report: @MainActor (String) -> Void
    private let loader: PreviewLoader
    private let files: WorkPool
    private let scan = LatestTask()
    private let marks = LatestTask()
    private var snapshot = CollectionNotesSnapshot(notes: [:], digest: nil)
    private var marksBusy = false
    private var materials: MaterialLibrary?
    private var visible: [String] = []
    private var recent: [String] = []
    private var reported = Set<String>()
    private var worker: Task<Void, Never>?
    private var workerID = UUID()

    package init(
        store: CollectionNotesStore, work: WorkPool, report: @escaping @MainActor (String) -> Void = { _ in },
        loader: @escaping PreviewLoader = StructureCollectionPreview.render
    ) {
        self.store = store
        files = work
        self.report = report
        self.loader = loader
    }

    package var pageCount: Int { max(1, (matches.count + Self.pageSize - 1) / Self.pageSize) }
    private var pageRange: Range<Int> {
        let start = min(pageIndex * Self.pageSize, matches.count)
        return start..<min(start + Self.pageSize, matches.count)
    }
    package var pageEntries: [CollectionEntry] { Array(matches[pageRange]) }
    package var pendingPreviewCount: Int { visible.filter { previews[$0] == nil }.count }
    package var cachedPixelBytes: Int { previews.values.reduce(0) { $0 + ($1.image?.pixels.count ?? 0) } }
    package var persistentMarks: Bool { store.directory != nil }
    package var isReady: Bool { listing != nil && !loading && failure.isEmpty }
    package var canMark: Bool { isReady && !saving && (notesFailure.isEmpty || marksBusy) }

    package func accepts(_ entry: CollectionEntry, revision: UUID) -> Bool {
        self.revision == revision && isReady && listing?.entries.contains(where: { $0 == entry }) == true
    }

    package func load(_ folder: URL) {
        guard !saving else { return }
        let previousFolder = listing?.root
        requestedFolder = folder
        loading = true
        failure = ""
        revision = UUID()
        listing = nil
        matches = []
        notes = [:]
        notesFailure = ""
        marksBusy = false
        stopPreviews()
        visible = []
        previews = [:]
        recent = []
        let store = store
        let files = files
        scan.start { [self] ticket in
            do {
                let result = try await files.runCancellable { check in
                    let listing = try StructureCollectionIndex.scan(folder, check: check)
                    do { return (listing, try store.load(listing.root), String?.none) } catch {
                        return (listing, CollectionNotesSnapshot(notes: [:], digest: nil), Optional(error.localizedDescription))
                    }
                }
                guard scan.accepts(ticket) else { return }
                let changedFolder = previousFolder != result.0.root
                listing = result.0
                snapshot = result.1
                notes = snapshot.notes
                notesFailure = result.2 ?? ""
                reported = []
                if let error = result.2 { report("Collection marks unavailable: " + error) }
                for issue in result.0.issues { report("Collection: " + issue) }
                if result.0.limited { report("Collection scan reached its limit. Choose a smaller folder to see the remaining files.") }
                loading = false
                revision = UUID()
                refilter(resetPage: changedFolder)
            } catch is CancellationError {} catch {
                guard scan.accepts(ticket) else { return }
                loading = false
                failure = error.localizedDescription
                revision = UUID()
                report("Unable to read the collection: " + failure)
            }
        }
    }

    package func refresh() { if let requestedFolder { load(requestedFolder) } }

    package func setMaterials(_ materials: MaterialLibrary?) {
        let previous = self.materials
        self.materials = materials
        var seen = Set((previous?.resourceIssues ?? []).prefix(128))
        for issue in (materials?.resourceIssues ?? []).prefix(128) where seen.insert(issue).inserted {
            report("Collection textures: " + issue)
        }
        guard previous?.fingerprint != materials?.fingerprint else { return }
        stopPreviews()
        previews = [:]
        recent = []
        reported = []
        pump()
    }

    package func note(for id: String) -> CollectionNote { notes[id] ?? CollectionNote() }

    package func mark(_ note: CollectionNote, for id: String) {
        guard canMark, let listing, listing.entries.contains(where: { $0.id == id }), note != self.note(for: id) else { return }
        var updated = notes
        if note == CollectionNote() { updated[id] = nil } else { updated[id] = note }
        let next = updated
        let expected = snapshot
        let store = store
        let files = files
        saving = true
        notesFailure = ""
        marksBusy = false
        marks.start { [self] ticket in
            defer { if marks.accepts(ticket) { saving = false } }
            do {
                let saved = try await files.run { try store.save(next, root: listing.root, expected: expected) }
                guard marks.accepts(ticket) else { return }
                snapshot = saved
                notes = saved.notes
                refilter(resetPage: false)
            } catch {
                guard marks.accepts(ticket) else { return }
                notesFailure = error.localizedDescription
                marksBusy = error is CollectionNotesBusy
                report("Unable to save collection marks: " + notesFailure)
            }
        }
    }

    package func page(_ index: Int) {
        let next = min(max(0, index), pageCount - 1)
        guard next != pageIndex else { return }
        pageIndex = next
        retainVisiblePage()
    }

    package func show(_ id: String) {
        guard pageEntries.contains(where: { $0.id == id }) else { return }
        if !visible.contains(id), visible.count < Self.pageSize { visible.append(id) }
        if previews[id] != nil { touch(id) }
        pump()
    }

    package func hide(_ id: String) {
        visible.removeAll { $0 == id }
        if inFlight == id {
            stopPreviews()
            pump()
        }
    }

    package func suspend() {
        scan.cancel()
        loading = false
        visible = []
        stopPreviews()
    }

    package func resume() {
        revision = UUID()
        pump()
    }

    package func waitUntilIdle() async {
        await scan.wait()
        await marks.wait()
        await worker?.value
    }

    private func refilter(resetPage: Bool = true) {
        matches = listing?.matching(query: query, filter: notesFailure.isEmpty || marksBusy ? filter : .all, format: format, order: order, notes: notes) ?? []
        pageIndex = resetPage ? 0 : min(pageIndex, pageCount - 1)
        retainVisiblePage()
    }

    private func retainVisiblePage() {
        let ids = Set(pageEntries.map(\.id))
        visible.removeAll { !ids.contains($0) }
        if let inFlight, !visible.contains(inFlight) { stopPreviews() }
        pump()
    }

    private func stopPreviews() {
        workerID = UUID()
        worker?.cancel()
        worker = nil
        inFlight = nil
    }

    private func touch(_ id: String) {
        recent.removeAll { $0 == id }
        recent.append(id)
        while recent.count > Self.imageLimit { previews[recent.removeFirst()] = nil }
    }

    private func pump() {
        guard worker == nil, !loading, let materials else { return }
        let ticket = UUID()
        workerID = ticket
        let graphics = files
        let loader = loader
        worker = Task { [self] in
            defer {
                if workerID == ticket {
                    worker = nil
                    inFlight = nil
                }
            }
            while !Task.isCancelled, workerID == ticket,
                let id = visible.first(where: { previews[$0] == nil }),
                let entry = matches[pageRange].first(where: { $0.id == id })
            {
                inFlight = id
                let result: CollectionThumbnail
                do { result = try await graphics.runCancellable { check in try loader(entry, materials, check) } } catch is CancellationError { return } catch {
                    result = CollectionThumbnail(image: nil, size: nil, message: error.localizedDescription)
                }
                guard workerID == ticket, !Task.isCancelled, visible.contains(id) else { return }
                previews[id] = result
                touch(id)
                if !result.message.isEmpty, reported.insert(id).inserted { report(entry.id + ": " + result.message) }
            }
        }
    }
}
