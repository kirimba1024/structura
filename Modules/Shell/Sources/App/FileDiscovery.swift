import AppKit
import Concurrency
import Formats
import Foundation
import PixelUI
import SwiftUI
import UniformTypeIdentifiers
import WorldFiles

enum FileDiscovery {
    struct Match: Identifiable, Sendable {
        let url: URL
        let candidate: Bool
        var id: String { url.path }
    }

    struct Results: Sendable {
        var matches: [Match] = []
        var limited = false
    }

    private static let resultLimit = 200
    private static let scanLimit = 5000
    private static let metadataName = NSMetadataItemFSNameKey
    private static let resourceKeys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .volumeIsLocalKey]

    static var openTypes: [UTType] {
        [.folder, .zip, .json] + (StructureFormat.extensions + ["dat", "structurajigsaw", "mcmeta"]).compactMap { UTType(filenameExtension: $0) }
    }

    static func openInput(_ url: URL) -> RecentDocument {
        if WorldDirectory.isDirectory(url) {
            let level = url.appendingPathComponent("level.dat")
            let pack = url.appendingPathComponent("pack.mcmeta")
            let isPack = (try? pack.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            let isWorld = (try? level.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            return RecentDocument(url, kind: isPack && !isWorld ? .jigsaw : .world)
        }
        if url.lastPathComponent.lowercased() == "pack.mcmeta" {
            return RecentDocument(url.deletingLastPathComponent(), kind: .jigsaw)
        }
        let ext = url.pathExtension.lowercased()
        if StructureFormat.extensions.contains(ext) { return RecentDocument(url, kind: .structure) }
        if ["structurajigsaw", "zip", "json"].contains(ext) { return RecentDocument(url, kind: .jigsaw) }
        return RecentDocument(WorldDirectory.resolvingLevelFile(url), kind: .world)
    }

    static func scope(_ url: URL) -> URL? {
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL
        guard root.isFileURL, !home.pathComponents.starts(with: root.pathComponents),
            let values = try? root.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey, .volumeURLKey]),
            values.isDirectory == true, values.volumeIsLocal == true, values.volume?.standardizedFileURL.path != root.path
        else { return nil }
        return root
    }

    static func known(_ urls: [URL]) -> Results {
        let matches = urls.compactMap { url -> Match? in
            guard let values = try? url.resourceValues(forKeys: resourceKeys), values.volumeIsLocal == true,
                values.isDirectory == true || values.isRegularFile == true
            else { return nil }
            return Match(url: url.standardizedFileURL, candidate: false)
        }
        return merge([matches])
    }

    @MainActor static func indexed(in roots: [URL], kind: RecentDocument.Kind, files: WorkPool) async throws -> Results {
        guard !roots.isEmpty else { return Results() }
        let query = NSMetadataQuery()
        query.searchScopes = roots
        query.predicate = predicate(kind)
        guard query.start() else { return Results(limited: true) }
        defer { query.stop() }
        let deadline = ContinuousClock.now + .seconds(2)
        while query.isGathering, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(60))
        }
        query.disableUpdates()
        var paths: [URL] = []
        for index in 0..<min(query.resultCount, resultLimit) {
            guard let item = query.result(at: index) as? NSMetadataItem,
                let path = item.value(forAttribute: NSMetadataItemPathKey) as? String
            else { continue }
            paths.append(URL(fileURLWithPath: path))
        }
        let limited = query.isGathering || query.resultCount > resultLimit
        let collected = paths
        return try await files.run {
            let matches = collected.compactMap { path -> Match? in
                guard let values = try? path.resourceValues(forKeys: resourceKeys), let match = match(path, kind: kind, values: values),
                    roots.contains(where: { contains(path, under: $0) && contains(match.url, under: $0) })
                else { return nil }
                return match
            }
            let results = merge([matches])
            return Results(matches: results.matches, limited: limited || results.limited)
        }
    }

    static func scan(_ root: URL, kind: RecentDocument.Kind, check: @Sendable () throws -> Void) throws -> Results {
        guard let root = scope(root) else { return Results(limited: true) }
        let deadline = ContinuousClock.now + .seconds(2)
        var limited = false
        guard
            let entries = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: Array(resourceKeys), options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    limited = true
                    return true
                })
        else { return Results(limited: true) }
        var matches: [Match] = []
        for (index, entry) in entries.enumerated() {
            try check()
            if index >= scanLimit || ContinuousClock.now >= deadline || matches.count >= resultLimit {
                limited = true
                break
            }
            guard let url = entry as? URL, let values = try? url.resourceValues(forKeys: resourceKeys),
                values.isSymbolicLink != true, values.volumeIsLocal == true
            else {
                entries.skipDescendants()
                continue
            }
            if let match = match(url, kind: kind, values: values), contains(match.url, under: root) {
                matches.append(match)
            }
        }
        let results = merge([matches])
        return Results(matches: results.matches, limited: limited || results.limited)
    }

    static func merge(_ groups: [[Match]]) -> Results {
        var seen = Set<String>()
        let matches = groups.joined().filter { seen.insert($0.id).inserted }
        return Results(matches: Array(matches.prefix(resultLimit)), limited: matches.count > resultLimit)
    }

    private static func contains(_ url: URL, under root: URL) -> Bool {
        url.standardizedFileURL.pathComponents.starts(with: root.pathComponents)
            && url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: root.pathComponents)
    }

    private static func match(_ url: URL, kind: RecentDocument.Kind, values: URLResourceValues) -> Match? {
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.volumeIsLocal == true else { return nil }
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        switch kind {
        case .world:
            guard name == "level.dat" else { return nil }
            return Match(url: url.deletingLastPathComponent(), candidate: false)
        case .structure:
            return StructureFormat.extensions.contains(ext) ? Match(url: url, candidate: false) : nil
        case .jigsaw:
            if name == "pack.mcmeta" { return Match(url: url.deletingLastPathComponent(), candidate: true) }
            return ["structurajigsaw", "zip"].contains(ext) ? Match(url: url, candidate: ext == "zip") : nil
        }
    }

    private static func predicate(_ kind: RecentDocument.Kind) -> NSPredicate {
        func name(_ value: String) -> NSPredicate { NSPredicate(format: "%K ==[c] %@", metadataName, value) }
        func suffix(_ value: String) -> NSPredicate { NSPredicate(format: "%K ENDSWITH[c] %@", metadataName, "." + value) }
        switch kind {
        case .world: return name("level.dat")
        case .structure: return NSCompoundPredicate(orPredicateWithSubpredicates: StructureFormat.extensions.map(suffix))
        case .jigsaw: return NSCompoundPredicate(orPredicateWithSubpredicates: [name("pack.mcmeta"), suffix("structurajigsaw"), suffix("zip")])
        }
    }
}

struct FileDiscoverySheet: View {
    @Bindable var session: DocumentSession
    @State private var folder: URL?
    @State private var scan = false
    @State private var running = true
    @State private var choosingFolder = false
    @State private var matches: [FileDiscovery.Match] = []
    @State private var message = ""
    @State private var filter = ""
    @State private var pageIndex = 0
    @FocusState private var searching: Bool

    private struct Query: Equatable {
        let kind: RecentDocument.Kind
        let folder: URL?
        let scan: Bool
    }

    var body: some View {
        let kind = session.fileDiscoveryKind
        let query = Query(kind: kind, folder: folder, scan: scan)
        let visible = filter.isEmpty ? matches : matches.filter { $0.url.path.localizedCaseInsensitiveContains(filter) }
        let page = ListPage(index: pageIndex, total: visible.count, size: 6)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Find").font(Appearance.title)
                Spacer()
                IconActionButton(CommandIcon.cancel.symbol, title: "Close file search", detail: "Cancel the search and return to the workspace.") {
                    session.sheet = nil
                }.keyboardShortcut(.cancelAction)
            }
            Picker(
                "Type",
                selection: Binding(
                    get: { session.fileDiscoveryKind },
                    set: { kind in
                        session.fileDiscoveryKind = kind
                        matches = []
                        message = ""
                        running = true
                        pageIndex = 0
                    })
            ) {
                ForEach(RecentDocument.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            HStack(spacing: 4) {
                TextField("Filter by name or path", text: $filter).modifier(PixelTextFieldAppearance()).focused($searching)
                    .hoverHint("Filter by name or path\nShow matching files from the current results.")
                TextActionButton(
                    "Choose folder…", symbol: CommandIcon.open.symbol, detail: "Add a local folder to the search.",
                    disabledReason: choosingFolder ? "Finish choosing the current folder." : nil
                ) { choosingFolder = true }
                if folder != nil {
                    TextActionButton(
                        "Scan folder", detail: "Read a limited number of entries in the chosen folder directly.",
                        disabledReason: scan ? "This search already includes a direct scan." : nil
                    ) { scan = true }
                }
            }
            if let folder { Text(folder.path).font(Appearance.note).lineLimit(1).truncationMode(.middle).hoverHint(folder.path) }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(visible[page.rows]) { row($0, kind: kind) }
                    if visible.isEmpty, !running { PanelNote("No matching files in the current results.") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 248)
            ListPageControls(page, subject: "files") { pageIndex = $0 }
            HStack(spacing: 4) {
                if running { ProgressView().controlSize(.small) }
                PanelNote(running ? "Searching local folders…" : message)
            }.frame(minHeight: Appearance.controlHeight)
        }
        .padding(12).frame(width: 640).background(Appearance.paper)
        .task(id: query) { await refresh(query) }
        .task(id: choosingFolder) { if choosingFolder { await chooseFolder() } }
        .onAppear { searching = true }
        .onChange(of: filter) { _, _ in pageIndex = 0 }
        .onChange(of: page.index) { _, index in pageIndex = index }
    }

    private func row(_ match: FileDiscovery.Match, kind: RecentDocument.Kind) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(match.url.lastPathComponent).lineLimit(1)
                Text((match.candidate ? "Possible " : "") + kind.rawValue + " · " + match.url.deletingLastPathComponent().path)
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: .infinity, alignment: .leading).hoverHint(match.url.path)
            IconActionButton("folder", title: "Show in Finder", detail: match.url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([match.url])
            }
            TextActionButton("Open", detail: "Open " + match.url.lastPathComponent + " using the usual document checks.") {
                session.openDiscoveredFile(RecentDocument(match.url, kind: kind))
            }
        }.padding(4).background(Appearance.input)
    }

    private func chooseFolder() async {
        defer { if !Task.isCancelled { choosingFolder = false } }
        let panel = NSOpenPanel()
        panel.title = "Choose search folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = folder ?? (session.fileDiscoveryKind == .world ? WorldLocations.minecraftSaves : session.preferences.structureCollection)
        guard let url = await session.chooseFile(panel, allowingAttachedSheet: true), session.sheet == .findFiles else { return }
        do {
            let scope = try await session.catalog.files.run { FileDiscovery.scope(url) }
            guard !Task.isCancelled, session.sheet == .findFiles else { return }
            guard let scope else {
                message = "Choose a specific local folder. The home folder, a whole volume and network locations are outside this search."
                return
            }
            scan = false
            folder = scope
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, session.sheet == .findFiles else { return }
            message = "Unable to use the search folder. " + error.localizedDescription
        }
    }

    private func refresh(_ query: Query) async {
        running = true
        message = ""
        let kind = query.kind
        let recent = session.preferences.recentDocuments.filter { $0.kind == kind }.map(\.url)
        let shortcuts = kind == .world ? session.catalog.worldShortcuts.filter(\.available).map(\.url) : []
        let saves = kind == .world ? WorldLocations.minecraftSaves : nil
        let roots =
            [saves, kind == .structure ? session.preferences.structureCollection : nil, query.folder].compactMap { $0 }
            + recent.map { $0.deletingLastPathComponent() }
        do {
            let known = try await session.catalog.files.run { FileDiscovery.known(recent + shortcuts) }
            guard !Task.isCancelled, session.fileDiscoveryKind == kind else { return }
            matches = known.matches
            let scopes = try await session.catalog.files.run {
                var seen = Set<URL>()
                return roots.compactMap(FileDiscovery.scope).filter { seen.insert($0).inserted }
            }
            let indexed = try await FileDiscovery.indexed(in: scopes, kind: kind, files: session.catalog.files)
            let scanned =
                if let folder = query.folder, query.scan {
                    try await session.catalog.files.runCancellable { check in try FileDiscovery.scan(folder, kind: kind, check: check) }
                } else { FileDiscovery.Results() }
            guard !Task.isCancelled, session.fileDiscoveryKind == kind else { return }
            let combined = FileDiscovery.merge([known.matches, indexed.matches, scanned.matches])
            matches = combined.matches
            if combined.limited || known.limited || indexed.limited || scanned.limited {
                message = "Results are incomplete. Search limits or unreadable entries were reached."
            } else {
                message = query.folder != nil && !query.scan ? "Folder results use Spotlight. Scan folder can include unindexed files." : ""
            }
        } catch is CancellationError {} catch {
            guard !Task.isCancelled, session.fileDiscoveryKind == kind else { return }
            message = "Unable to finish the search. " + error.localizedDescription
        }
        if !Task.isCancelled, session.fileDiscoveryKind == kind { running = false }
    }
}

extension DocumentSession {
    func chooseDocument() {
        let panel = NSOpenPanel()
        panel.title = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = FileDiscovery.openTypes
        panel.directoryURL = editing?.structure?.file.deletingLastPathComponent() ?? WorldLocations.minecraftSaves
        panel.message = "Choose a Minecraft world, structure, or Jigsaw project or datapack."
        let origin = workshop.documentForPresentation
        let revision = workspaceRevision
        Task {
            guard let url = await chooseFile(panel), workshop.documentForPresentation === origin, workspaceRevision == revision else { return }
            do {
                let entry = try await catalog.files.run { FileDiscovery.openInput(url) }
                guard !Task.isCancelled, !closing, sheet == nil, workshop.documentForPresentation === origin, workspaceRevision == revision,
                    !exit.busy, !application.resourcesChanging, displayedOpeningStage == nil
                else { return }
                switch entry.kind {
                case .world: await openWorld(entry.url)
                case .structure: workshop.openStructureFile(entry.url)
                case .jigsaw: runJigsawCommand { try await self.openJigsawFileNow(entry.url) }
                }
            } catch is CancellationError {
            } catch {
                issues.report("Open: " + error.localizedDescription, code: "open.file_type")
            }
        }
    }

    @discardableResult func openDiscoveredFile(_ entry: RecentDocument) -> Task<Void, Never>? {
        guard sheet == .findFiles, fileDiscoveryKind == entry.kind, !closing, workshop.documentForPresentation === self else { return nil }
        let revision = workspaceRevision
        let editing = editing
        let isJigsaw = workshop.isJigsawRoom
        let window = dialogs.window ?? applicationRoot.dialogs.window
        sheet = nil
        return Task { [weak self] in
            let dismissed = (try? await WindowDialogs.waitForDismissedSheets(in: window.map { [$0] } ?? [])) == true
            guard !Task.isCancelled, let self, !closing, sheet == nil, workshop.documentForPresentation === self,
                !workshop.collectionShown, workshop.isJigsawRoom == isJigsaw, workspaceRevision == revision, self.editing === editing,
                fileDiscoveryKind == entry.kind, !exit.busy, !application.resourcesChanging, displayedOpeningStage == nil
            else { return }
            guard dismissed else {
                issues.report("File search could not open the result. Close the current dialog and try again.", code: "open.file_search")
                return
            }
            openRecent(entry)
        }
    }
}
