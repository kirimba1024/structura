import Assets
import Concurrency
import DataUI
import Editing
import Formats
import PixelUI
import SwiftUI
import Workshop
import WorldModel

struct CollectionPasteTarget {
    private let title: String?
    let unavailable: String?

    @MainActor init(_ document: DocumentSession) {
        title = document.commandContext == .document && document.editing != nil ? document.documentContextTitle : nil
        unavailable = document.workshop.busy ? "Wait for the current operation to finish" : document.editorModeUnavailable(closingStructureCollection: true)
    }

    func detail(_ action: String) -> String {
        guard let title else { return action + "." }
        return action + " in " + title + "."
    }
}

struct StructureCollectionPanel: View {
    private struct PageIdentity: Hashable {
        let folder: URL
        let index: Int
    }

    let session: DocumentSession
    let preparedMaterials: MaterialLibrary?
    @Bindable var workshop: StructureWorkshop
    @Bindable var collection: StructureCollection
    @State private var resourceFailure = ""
    @State private var resourcesLoading = false
    @State private var pictures = CollectionPictureCache()
    @State private var savingClipboard: LibraryCopyInput?

    init(session: DocumentSession, materials: MaterialLibrary? = nil) {
        self.session = session.applicationRoot
        preparedMaterials = materials
        workshop = session.workshop
        collection = session.workshop.collection
    }

    private var resourceFiles: [URL] { [session.client].compactMap { $0 } + session.application.resourcePacks }

    var body: some View {
        let document = workshop.documentForPresentation ?? session
        let pasteTarget = CollectionPasteTarget(document)
        VStack(alignment: .leading, spacing: 8) {
            header(pasteTarget)
            filters
            if let input = savingClipboard {
                StructureLibrarySavePanel(input: input, busy: workshop.librarySave != nil, message: workshop.librarySaveMessage) {
                    workshop.saveClipboardToLibrary($0)
                }
            }
            if let listing = collection.listing {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 184), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(collection.pageEntries) { entry in
                            StructureCollectionTile(
                                entry: entry, collection: collection, pictures: pictures,
                                disabled: workshop.busy || workshop.placingLibraryCopy || document.editing?.fileBusy == true,
                                pasteTarget: pasteTarget, open: { workshop.openCollectionEntry(entry, revision: collection.revision) },
                                paste: { workshop.pasteCollectionEntry(entry, revision: collection.revision) })
                        }
                    }.padding(1)
                    if collection.matches.isEmpty {
                        Text("Change the search or filters, or choose another folder.")
                            .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).padding(.vertical, 24)
                    }
                }.id(PageIdentity(folder: listing.root, index: collection.pageIndex))
            } else {
                VStack(spacing: 8) {
                    if collection.loading {
                        ProgressView().controlSize(.small).accessibilityLabel("Reading collection")
                        PanelNote("Reading structures…")
                    } else {
                        PanelNote(collection.failure.isEmpty ? "Choose a folder to browse structures." : "The collection folder could not be read.")
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            feedback
            if let listing = collection.listing { footer(listing) }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Appearance.paper).foregroundStyle(Appearance.ink).font(Appearance.body)
            .buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).hoverHints()
            .onExitCommand {
                if workshop.cancelCollectionOpen() { return }
                if let opening = workshop.opening { opening.cancelOpening() } else if !collection.saving { workshop.collectionShown = false }
            }
            .task(id: resourceFiles) { await prepareResources() }
    }

    private func header(_ pasteTarget: CollectionPasteTarget) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Structures").font(Appearance.title)
                if let root = collection.requestedFolder ?? collection.listing?.root {
                    let path = root.absoluteURL.path
                    let folder = root.lastPathComponent.isEmpty ? path : root.lastPathComponent
                    Text(root.standardizedFileURL == collection.savedDirectory?.standardizedFileURL ? "Saved copies" : folder)
                        .font(Appearance.note).lineLimit(1).truncationMode(.middle)
                        .hoverHint(path)
                }
            }
            Spacer(minLength: 4)
            TextActionButton(
                "Paste file…", symbol: CommandIcon.paste.symbol, detail: pasteTarget.detail("Choose a supported structure file and place a copy"),
                disabledReason: pasteTarget.unavailable
            ) { workshop.pasteStructureFile() }
            TextActionButton(
                "Save clipboard…", symbol: CommandIcon.save.symbol, detail: "Save a named reusable copy with its tags and anchor in Structures.",
                disabledReason: session.application.clipboard == nil && (workshop.activeEditor ?? session).editing?.clipboard == nil
                    ? "Copy a selection first" : nil
            ) {
                if savingClipboard != nil {
                    savingClipboard = nil
                } else {
                    savingClipboard = workshop.makeLibraryCopyInput()
                }
            }
            IconActionButton("exclamationmark.triangle", title: "Issues", detail: "Read collection and preview errors.") {
                workshop.documentForPresentation?.sheet = .issues
            }
            IconActionButton(
                CommandIcon.open.symbol, title: "Choose collection folder", detail: "Browse structures without changing their files.",
                disabledReason: collection.saving || workshop.busy ? "Wait for the current operation." : nil
            ) { workshop.chooseCollectionFolder() }
            IconActionButton(
                CommandIcon.refresh.symbol, title: "Refresh collection", detail: "Read the file list again and refresh visible previews.",
                disabledReason: collection.requestedFolder == nil
                    ? "Choose a folder first."
                    : collection.loading || collection.saving || workshop.busy ? "Wait for the current operation to finish." : nil
            ) { collection.refresh() }
            IconActionButton(
                "xmark", title: "Close collection · Esc", detail: "Return to your current document and its pending changes.",
                disabledReason: collection.saving ? "Wait for collection marks to finish saving." : nil
            ) {
                workshop.opening?.cancelOpening()
                workshop.collectionShown = false
            }
        }
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                search
                choices
            }
            VStack(alignment: .leading, spacing: 8) {
                search
                choices
            }
        }
    }

    private var search: some View {
        TextField("Search names and folders", text: $collection.query).modifier(PixelTextFieldAppearance())
            .accessibilityLabel("Search structure collection").frame(minWidth: 160)
    }

    private var choices: some View {
        HStack(spacing: 8) {
            Picker("Review", selection: $collection.filter) {
                ForEach(CollectionFilter.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 136).disabled(!collection.canFilterByReview).accessibilityLabel("Filter by review")
            Picker("Format", selection: $collection.format) {
                Text("All formats").tag("")
                Text("Saved copies").tag(CollectionEntry.savedFormat)
                ForEach(StructureFormat.extensions, id: \.self) { Text($0.uppercased()).tag($0) }
            }.labelsHidden().frame(width: 112).accessibilityLabel("Filter by format")
            Picker("Order", selection: $collection.order) {
                ForEach(CollectionOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 104).accessibilityLabel("Sort collection")
        }
    }

    @ViewBuilder private var feedback: some View {
        let listing = collection.listing
        let fileMessage = (workshop.activeEditor ?? session).editing?.statusModel.fileMessage ?? ""
        let refreshing = collection.loading && listing != nil
        let openFailure = workshop.collectionOpenFailure
        if refreshing || !collection.failure.isEmpty || listing?.folderFailure != nil || !collection.notesFailure.isEmpty || openFailure != nil
            || resourcesLoading || !resourceFailure.isEmpty || workshop.opening != nil || workshop.collectionOpenEntry != nil || listing?.limited == true
            || listing?.issues.isEmpty == false || !fileMessage.isEmpty
        {
            ContentSizedScrollView(maximumHeight: 116) {
                VStack(alignment: .leading, spacing: 4) {
                    collectionOpenFeedback(openFailure)
                    if refreshing { PanelNote("Refreshing structures…") }
                    if let failure = listing?.folderFailure { notice("Collection folder unavailable. " + failure) { collection.refresh() } }
                    if !collection.failure.isEmpty { notice(collection.failure) { collection.refresh() } }
                    if !collection.notesFailure.isEmpty {
                        if collection.marksAvailable {
                            PanelNote(collection.notesFailure)
                        } else {
                            notice("Marks unavailable: " + collection.notesFailure) { collection.refresh() }
                        }
                    }
                    if listing?.limited == true {
                        PanelNote("This folder exceeds the collection scan limit. Choose a smaller folder to see the remaining files.")
                    }
                    if listing?.issues.isEmpty == false { PanelNote("Some files could not be listed. See Issues for details.") }
                    if !fileMessage.isEmpty { PanelNote(fileMessage) }
                    if resourcesLoading { PanelNote("Preparing Minecraft textures…") }
                    if !resourceFailure.isEmpty {
                        HStack(spacing: 8) {
                            PanelNote(resourceFailure)
                            IconActionButton(
                                CommandIcon.open.symbol, title: "Choose client…", detail: "Choose an installed Minecraft client for structure previews."
                            ) { session.chooseClient() }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func collectionOpenFeedback(_ failure: StructureWorkshop.CollectionOpenFailure?) -> some View {
        if let opening = workshop.opening {
            OpeningProgressNotice(session: opening)
        } else if let entry = workshop.collectionOpenEntry {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                PanelNote("Opening " + entry.name + "…")
                TextActionButton("Cancel", symbol: CommandIcon.stop.symbol, detail: "Keep the current document.") { _ = workshop.cancelCollectionOpen() }
            }
        }
        if let failure {
            let retry: (() -> Void)? = workshop.collectionEntryToRetry == nil ? nil : { workshop.retryCollectionOpen() }
            notice("Could not open " + failure.name + ": " + failure.message, retry: retry)
        }
    }

    private func footer(_ listing: CollectionListing) -> some View {
        HStack(spacing: 8) {
            Text("\(collection.matches.count) of \(listing.entries.count)").font(Appearance.note).monospacedDigit()
            if !collection.persistentMarks { Text("Temporary marks · not saved").font(Appearance.note) }
            if collection.saving { Text("Saving marks…").font(Appearance.note) }
            Spacer(minLength: 4)
            ListPageControls(ListPage(index: collection.pageIndex, total: collection.matches.count, size: StructureCollection.pageSize), show: collection.page)
        }.frame(minHeight: Appearance.controlHeight)
    }

    private func notice(_ message: String, retry: (() -> Void)?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ActionIcon("exclamationmark.triangle")
            Text(message).font(Appearance.note).textSelection(.enabled).lineLimit(4).hoverHint(message)
            Spacer(minLength: 0)
            if let retry {
                IconActionButton(CommandIcon.refresh.symbol, title: "Retry", detail: "Retry this collection operation.", action: retry)
                    .disabled(collection.loading || collection.saving || workshop.busy)
            }
        }.padding(8).background(Appearance.input).border(Appearance.muted)
    }

    func prepareResources() async {
        resourcesLoading = true
        resourceFailure = ""
        defer { if !Task.isCancelled { resourcesLoading = false } }
        do {
            let materials: MaterialLibrary
            if let preparedMaterials {
                materials = preparedMaterials
            } else if let ready = (workshop.activeEditor ?? session).editing?.exportMaterials, ready.sourceArchives == resourceFiles {
                materials = ready
            } else {
                guard let client = session.client else {
                    collection.setMaterials(nil)
                    resourceFailure = "Choose an installed Minecraft client for textured previews."
                    return
                }
                materials = try await session.application.resources.load(from: client, packs: session.application.resourcePacks, using: WorkPool.graphics)
            }
            try Task.checkCancellation()
            collection.setMaterials(materials)
            session.issues.reportResourceWarnings(materials.resourceIssues)
        } catch is CancellationError {} catch {
            guard !Task.isCancelled else { return }
            collection.setMaterials(nil)
            let reason = error.localizedDescription
            resourceFailure = reason
            session.issues.report("Unable to load resources: " + reason, code: "resources.load")
        }
    }
}

struct StructureCollectionTile: View {
    let entry: CollectionEntry
    @Bindable var collection: StructureCollection
    let pictures: CollectionPictureCache
    let disabled: Bool
    let pasteTarget: CollectionPasteTarget
    let open: () -> Void
    let paste: () -> Void
    private var thumbnail: CollectionThumbnail? { collection.previews[entry.id] }
    private var openHint: String {
        let detail = thumbnail?.message ?? ""
        return "Open " + entry.name + "\n" + (detail.isEmpty ? "Edit an independent saved copy or open the structure file." : detail)
    }
    private var unavailable: String? {
        if !collection.failure.isEmpty { return "Refresh the collection before using this card" }
        return disabled || !collection.isReady || collection.saving ? "Wait for the current operation to finish" : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name).font(Appearance.body).lineLimit(1).truncationMode(.middle)
                    ZStack {
                        Appearance.input
                        if let picture = pictures.image(thumbnail) {
                            Image(decorative: picture, scale: 1).resizable().interpolation(.none).scaledToFit()
                        } else if collection.inFlight == entry.id {
                            ProgressView().controlSize(.small)
                        } else {
                            ActionIcon(thumbnail?.issue == nil ? "cube" : "exclamationmark.triangle").foregroundStyle(Appearance.secondaryInk)
                        }
                    }.frame(height: 104)
                    HStack(spacing: 4) {
                        Text(entry.savedCopy == nil ? entry.format.uppercased() : "Saved copy")
                        Spacer(minLength: 0)
                        if let size = thumbnail?.size {
                            Text("\(size.x)×\(size.y)×\(size.z)")
                        } else {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file))
                        }
                        if thumbnail?.issue != nil { ActionIcon("exclamationmark.triangle") }
                    }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1).frame(height: Appearance.inlineIconSize)
                    Text(thumbnail.map { $0.sourceDataVersion.map { "DataVersion \($0)" } ?? "DataVersion unavailable" } ?? " ")
                        .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                        .frame(height: Appearance.inlineIconSize).accessibilityHidden(thumbnail == nil)
                    if let note = thumbnail?.note, !note.isEmpty {
                        Text(note).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    }
                    Text(entry.savedCopy == nil ? entry.id : entry.tags.joined(separator: ", "))
                        .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1).truncationMode(.middle)
                    Label("Open", systemImage: "pencil").font(Appearance.note).foregroundStyle(Color.accentColor)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(reason: unavailable)
                .accessibilityLabel("Open " + entry.name).hoverHint(openHint)
            TextActionButton(
                "Paste", symbol: CommandIcon.paste.symbol, detail: pasteTarget.detail("Place a copy") + " The source stays unchanged.",
                disabledReason: unavailable ?? pasteTarget.unavailable, action: paste)
            if entry.supportsReview {
                HStack(spacing: 4) {
                    if collection.marksAvailable {
                        Picker(
                            "Review",
                            selection: Binding(
                                get: { collection.note(for: entry.id).review },
                                set: { review in
                                    var note = collection.note(for: entry.id)
                                    note.review = review
                                    collection.mark(note, for: entry.id)
                                })
                        ) {
                            ForEach(CollectionReview.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden().font(Appearance.note).accessibilityLabel("Review " + entry.name)
                        IconActionButton(
                            "structura.pack", title: "In pack", detail: "Mark this structure as included in your pack.",
                            selected: collection.note(for: entry.id).inPack
                        ) {
                            var note = collection.note(for: entry.id)
                            note.inPack.toggle()
                            collection.mark(note, for: entry.id)
                        }
                    } else {
                        Text("Marks unavailable").font(Appearance.note)
                    }
                }.frame(height: Appearance.controlHeight, alignment: .leading).disabled(!collection.canMark || disabled)
            }
        }.padding(6).background(Appearance.paper).border(Appearance.muted)
            .task(id: collection.revision) { if !Task.isCancelled { collection.show(entry.id) } }
            .onDisappear { collection.hide(entry.id) }
    }
}

private struct StructureLibrarySavePanel: View {
    @State private var input: LibraryCopyInput
    @State private var submitted = false
    let busy: Bool
    let message: String
    let save: (LibraryCopyInput) -> Void

    init(input: LibraryCopyInput, busy: Bool, message: String, save: @escaping (LibraryCopyInput) -> Void) {
        self.busy = busy
        self.message = message
        self.save = save
        _input = State(initialValue: input)
    }

    var body: some View {
        let result = submitted ? message : ""
        VStack(alignment: .leading, spacing: Appearance.grid) {
            HStack(spacing: Appearance.grid) {
                TextField("Name", text: $input.name).modifier(PixelTextFieldAppearance())
                    .hoverHint("Saved copy name\nName the clipboard copy to keep in Structures.")
                TextField("Tags", text: $input.tags).modifier(PixelTextFieldAppearance())
                    .hoverHint("Saved copy tags\nSeparate tags with commas. The Structures search also finds these tags.")
                TextActionButton("Save copy", symbol: CommandIcon.save.symbol, detail: "Save this copy with its exact data, mask and the anchor below.") {
                    submitted = true
                    save(input)
                }
            }
            Text("Source copy · \(input.clipboard.size.x) × \(input.clipboard.size.y) × \(input.clipboard.size.z)").font(Appearance.note)
            HStack(spacing: Appearance.grid) {
                Text("Anchor").font(Appearance.note)
                ForEach(BlockAxis.allCases, id: \.self) { axis in
                    PixelIntegerField(
                        "Saved copy anchor",
                        value: Binding(
                            get: { input.anchor[axis] },
                            set: { input.anchor = input.anchor.replacing(axis, with: $0) }),
                        range: 0...max(0, input.clipboard.size[axis.index] - 1), axis: axis.index,
                        detail: "Reference point for this library entry. Saving or closing this form keeps the current Paste anchor unchanged.")
                }
                Text("blocks").font(Appearance.note)
            }
            Text(result.isEmpty ? " " : result).font(Appearance.note).lineLimit(1).hoverHint(result).accessibilityHidden(result.isEmpty)
        }.disabled(reason: busy ? "Wait for the current save to finish" : nil)
    }
}

@MainActor final class CollectionPictureCache {
    private var values: [UUID: CGImage] = [:]
    private var recent: [UUID] = []

    func image(_ thumbnail: CollectionThumbnail?) -> CGImage? {
        guard let thumbnail, let raster = thumbnail.image else { return nil }
        if values[thumbnail.id] == nil {
            guard let image = PixelImage.rgba(Data(raster.pixels), width: raster.width, height: raster.height) else { return nil }
            values[thumbnail.id] = image
        }
        recent.removeAll { $0 == thumbnail.id }
        recent.append(thumbnail.id)
        while recent.count > StructureCollection.imageLimit { values[recent.removeFirst()] = nil }
        return values[thumbnail.id]
    }
}
