import AppKit
import DataUI
import Document
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct QuarantineRecordsPanel: View {
    let editing: EditingSession
    let center: ColumnAddress
    let preview: () -> Void
    @State private var review: QuarantineReview
    @State private var copying = false

    init(editing: EditingSession, center: ColumnAddress, preview: @escaping () -> Void) {
        self.editing = editing
        self.center = center
        self.preview = preview
        _review = State(initialValue: QuarantineReview(worker: editing.files))
    }

    var body: some View {
        let pageBusyReason: String? = review.loading ? "Reading nearby records…" : nil
        VStack(alignment: .leading, spacing: 8) {
            Text(summary).font(Appearance.note)
            if review.offset > 0 || review.query.map({ $0.entries.count < $0.total }) == true {
                PixelActionGroup {
                    IconActionButton(
                        CommandIcon.chevronLeft.symbol, title: "Previous records",
                        detail: "Show the previous page of unreadable records. World data stays unchanged.",
                        disabledReason: review.canGoBack ? nil : pageBusyReason ?? "This is the first page"
                    ) { review.previousPage() }
                    IconActionButton(
                        CommandIcon.chevronRight.symbol, title: "Next records", detail: "Show the next page of unreadable records. World data stays unchanged.",
                        disabledReason: review.canGoForward ? nil : pageBusyReason ?? "This is the last page"
                    ) { review.nextPage() }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(review.query?.entries ?? []) { entry in
                            Button {
                                review.chosen = entry
                                review.expanded = []
                            } label: {
                                Text(entry.id).font(Appearance.note).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(4)
                            }.buttonStyle(PixelButtonStyle(selected: review.chosen?.id == entry.id))
                                .hoverHint(entry.id + " · " + entry.record.reason)
                        }
                    }
                }.frame(width: 224)
                if let entry = review.chosen {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.record.reason).textSelection(.enabled)
                        if let point = entry.record.position {
                            PositionCoordinates(position: SIMD3(Double(point.x), Double(point.y), Double(point.z)), integral: true)
                        } else {
                            Text("Position unavailable; this record is shown at its source chunk.").font(Appearance.note)
                        }
                        ScrollView {
                            if review.inspecting {
                                Text("Reading record…").font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                LazyVStack(alignment: .leading, spacing: 2) {
                                    ForEach(review.rows) { row in
                                        HStack {
                                            Text(row.label).lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text(row.summary).lineLimit(1).hoverHint(row.summary)
                                        }.font(Appearance.note).padding(.leading, CGFloat(max(0, row.depth - 1)) * 12)
                                            .hoverHint(row.pathText + " · " + NBTOutline.typeName(row.tag))
                                    }
                                }.textSelection(.enabled)
                            }
                        }.frame(maxHeight: .infinity)
                        DisclosureGroup("Raw NBT bytes · \(entry.record.payload.count.formatted()) bytes") {
                            ScrollView {
                                Text(review.inspecting ? "Reading record…" : review.raw).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(height: 96)
                            if entry.record.payload.count > 65536 { Text("Showing the first 64 KiB; Copy raw NBT includes every byte.").font(Appearance.note) }
                            IconActionButton(
                                "doc.on.doc", title: "Copy raw NBT as Base64",
                                detail: "Copy the preserved raw NBT bytes as Base64. The source record stays unchanged."
                            ) {
                                copying = true
                                Task {
                                    defer { copying = false }
                                    if let text = try? await review.rawBase64() {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(text, forType: .string)
                                    }
                                }
                            }.disabled(reason: copying ? "Wait for the current copy to finish" : nil)
                        }
                        Text(entry.record.removalDescription).font(Appearance.note)
                        IconActionButton(
                            "trash", title: "Preview removal",
                            detail:
                                "Preview removing this unreadable record. Apply accepts the removal in memory; Save writes the document. Copy the raw NBT before accepting if you need it separately."
                        ) {
                            editing.acceptProposal(.quarantineRemoval(entry))
                            preview()
                        }.disabled(reason: removalUnavailable)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(review.selectionMessage).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(height: 320)
            if !review.problem.isEmpty { Text(review.problem).font(Appearance.note).lineLimit(2).hoverHint(review.problem) }
        }
        .task(id: review.requestedOffset) { await review.load(document: editing.document, center: center) }
        .task(id: InspectionRequest(record: review.chosen?.record, expanded: review.expanded)) { await review.inspect() }
    }

    private var summary: String {
        guard let query = review.query else { return "Reading 9 columns around chunk \(center.x), \(center.z)…" }
        let first = query.entries.isEmpty ? 0 : review.offset + 1
        let last = query.entries.isEmpty ? 0 : review.offset + query.entries.count
        let total = query.errors.isEmpty ? query.total.formatted() : "at least \(query.total.formatted())"
        return
            "Showing \(first)–\(last) of \(total) records in \(query.columns) nearby columns. Move to another chunk and reopen Issues to review that area."
    }

    private var removalUnavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current edit or file operation to finish" }
        if editing.preview != nil || editing.playerPreview { return "Apply or cancel the current preview first" }
        return editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil
    }

    private struct InspectionRequest: Equatable {
        let record: QuarantinedRecord?
        let expanded: Set<[NBTPath.Component]>
    }
}
