import Assets
import Concurrency
import DataUI
import Formats
import PixelUI
import SwiftUI
import Workshop

struct StructureCollectionPanel: View {
    let session: DocumentSession
    let preparedMaterials: MaterialLibrary?
    @Bindable var workshop: StructureWorkshop
    @Bindable var collection: StructureCollection
    @State private var resourceFailure = ""
    @State private var resourcesLoading = false
    @State private var openingEntry: CollectionEntry?
    @State private var openFailure = ""
    @State private var pictures = CollectionPictureCache()

    init(session: DocumentSession, materials: MaterialLibrary? = nil) {
        self.session = session.applicationRoot
        preparedMaterials = materials
        workshop = session.workshop
        collection = session.workshop.collection
    }

    private var resourceFiles: [URL] { [session.client].compactMap { $0 } + session.application.resourcePacks }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            filters
            if collection.loading { ProgressView().controlSize(.small).accessibilityLabel("Reading collection") }
            if !collection.failure.isEmpty {
                notice(collection.failure) { collection.refresh() }
            }
            if !collection.notesFailure.isEmpty {
                notice("Marks unavailable: " + collection.notesFailure) { collection.refresh() }
            }
            if !openFailure.isEmpty, let openingEntry {
                notice("Could not open " + openingEntry.file.lastPathComponent + ": " + openFailure) { open(openingEntry) }
            }
            if resourcesLoading { Text("Preparing Minecraft textures…").font(Appearance.note).foregroundStyle(Appearance.secondaryInk) }
            if !resourceFailure.isEmpty {
                HStack(spacing: 8) {
                    Text(resourceFailure).font(Appearance.note)
                    IconActionButton("folder", title: "Choose client…", detail: "Choose an installed Minecraft client for structure previews.") {
                        session.chooseClient()
                    }
                }
            }
            if let opening = workshop.opening { OpeningProgressNotice(session: opening) }
            if let listing = collection.listing {
                if listing.limited {
                    PanelNote("This folder exceeds the collection scan limit. Choose a smaller folder to see the remaining files.")
                }
                if !listing.issues.isEmpty {
                    PanelNote("Some files could not be listed. See Issues for details.")
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 184), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(collection.pageEntries) { entry in
                            StructureCollectionTile(entry: entry, collection: collection, pictures: pictures, disabled: workshop.busy, open: { open(entry) })
                        }
                    }.id(collection.revision).padding(1)
                    if collection.matches.isEmpty {
                        Text("Change the search or filters, or choose another folder.")
                            .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).padding(.vertical, 24)
                    }
                }
                footer
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Browse your collection").font(Appearance.title)
                    Text("Choose a folder of structures. Open a card to edit it in the structure workshop.")
                        .font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                    IconActionButton("folder", title: "Choose folder…", detail: "Choose the structure collection folder to browse.") {
                        workshop.chooseCollectionFolder()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Appearance.paper).foregroundStyle(Appearance.ink).font(Appearance.body)
            .buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).hoverHints()
            .onExitCommand {
                if let opening = workshop.opening { opening.cancelOpening() } else if !collection.saving { workshop.collectionShown = false }
            }
            .onChange(of: collection.listing?.root, initial: true) { _, root in
                if let root { session.application.preferences.structureCollection = root }
                openFailure = ""
            }
            .task(id: resourceFiles) { await prepareResources() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Structure collection").font(Appearance.title)
                if let root = collection.requestedFolder ?? collection.listing?.root {
                    Text(root.path).font(Appearance.note).lineLimit(1).truncationMode(.middle).hoverHint(root.path)
                }
            }
            Spacer(minLength: 4)
            IconActionButton("exclamationmark.triangle", title: "Issues", detail: "Read collection and preview errors.") {
                workshop.documentForPresentation?.sheet = .issues
            }
            IconActionButton(
                CommandIcon.open.symbol, title: "Choose collection folder", detail: "Browse structures without changing their files.",
                disabledReason: collection.saving || workshop.busy ? "Wait for the current operation." : nil
            ) { workshop.chooseCollectionFolder() }
            IconActionButton(
                CommandIcon.refresh.symbol, title: "Refresh collection", detail: "Read the file list again and refresh visible previews.",
                disabledReason: collection.requestedFolder == nil || collection.saving || workshop.busy
                    ? "Choose a folder and finish the current operation first." : nil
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
            }.labelsHidden().frame(width: 136).disabled(!collection.notesFailure.isEmpty).accessibilityLabel("Filter by review")
            Picker("Format", selection: $collection.format) {
                Text("All formats").tag("")
                ForEach(StructureFormat.extensions, id: \.self) { Text($0.uppercased()).tag($0) }
            }.labelsHidden().frame(width: 112).accessibilityLabel("Filter by format")
            Picker("Order", selection: $collection.order) {
                ForEach(CollectionOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 104).accessibilityLabel("Sort collection")
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("\(collection.matches.count) of \(collection.listing?.entries.count ?? 0)").font(Appearance.note)
            if !collection.persistentMarks { Text("Temporary marks · not saved").font(Appearance.note) }
            if collection.saving { Text("Saving marks…").font(Appearance.note) }
            Spacer(minLength: 4)
            if collection.pageCount > 1 {
                IconActionButton(
                    CommandIcon.chevronLeft.symbol, title: "Previous page", detail: "Browse the previous structures.",
                    disabledReason: collection.pageIndex == 0 ? "This is the first page." : nil
                ) { collection.page(collection.pageIndex - 1) }
                Text("\(collection.pageIndex+1) / \(collection.pageCount)").font(Appearance.note).monospacedDigit()
                IconActionButton(
                    CommandIcon.chevronRight.symbol, title: "Next page", detail: "Browse the next structures.",
                    disabledReason: collection.pageIndex + 1 == collection.pageCount ? "This is the last page." : nil
                ) { collection.page(collection.pageIndex + 1) }
            }
        }
    }

    private func notice(_ message: String, retry: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ActionIcon("exclamationmark.triangle")
            Text(message).font(Appearance.note).textSelection(.enabled).lineLimit(4).hoverHint(message)
            Spacer(minLength: 0)
            IconActionButton(CommandIcon.refresh.symbol, title: "Retry", detail: "Retry this collection operation.", action: retry)
                .disabled(collection.saving || workshop.busy)
            IconActionButton("folder", title: "Browse…", detail: "Choose a different structure collection folder.") { workshop.chooseCollectionFolder() }
                .disabled(collection.saving || workshop.busy)
        }.padding(8).background(Appearance.input).border(Appearance.muted)
    }

    private func open(_ entry: CollectionEntry) {
        guard !workshop.busy, !collection.saving, collection.accepts(entry, revision: collection.revision) else { return }
        let revision = collection.revision
        openingEntry = entry
        openFailure = ""
        collection.suspend()
        Task {
            do { try await workshop.openCollectionEntry(entry, revision: revision) } catch is CancellationError {} catch {
                openFailure = error.localizedDescription
                session.issues.report("Unable to open " + entry.file.lastPathComponent + ": " + openFailure)
            }
            if workshop.collectionShown { collection.resume() }
        }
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
        } catch is CancellationError {} catch {
            guard !Task.isCancelled else { return }
            collection.setMaterials(nil)
            resourceFailure = error.localizedDescription
            session.issues.report("Collection textures: " + resourceFailure)
        }
    }
}

private struct StructureCollectionTile: View {
    let entry: CollectionEntry
    @Bindable var collection: StructureCollection
    let pictures: CollectionPictureCache
    let disabled: Bool
    let open: () -> Void
    private var thumbnail: CollectionThumbnail? { collection.previews[entry.id] }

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
                            ActionIcon(thumbnail == nil ? "cube" : "exclamationmark.triangle").foregroundStyle(Appearance.secondaryInk)
                        }
                    }.frame(height: 104)
                    HStack(spacing: 4) {
                        Text(entry.format.uppercased())
                        Spacer(minLength: 0)
                        if let size = thumbnail?.size {
                            Text("\(size.x)×\(size.y)×\(size.z)")
                        } else {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file))
                        }
                        if thumbnail?.message.isEmpty == false { ActionIcon("exclamationmark.triangle") }
                    }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    if let thumbnail {
                        Text(thumbnail.sourceDataVersion.map { "DataVersion \($0)" } ?? "DataVersion unavailable")
                            .font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    }
                    Text(entry.id).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1).truncationMode(.middle)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(disabled || collection.saving)
                .accessibilityLabel("Open " + entry.name).hoverHint(
                    entry.id + (thumbnail?.message.isEmpty == false ? "\n" + thumbnail!.message : "\nOpen in the structure workshop."))
            HStack(spacing: 4) {
                if collection.notesFailure.isEmpty {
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
            }.disabled(!collection.canMark || disabled)
        }.padding(6).background(Appearance.paper).border(Appearance.muted)
            .onAppear { collection.show(entry.id) }
            .onDisappear { collection.hide(entry.id) }
    }
}

@MainActor private final class CollectionPictureCache {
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
