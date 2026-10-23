import Document
import DataUI
import Editing
import PixelUI
import WorldModel
import SwiftUI
import AppKit

struct QuarantineRecordsPanel: View {
    let editing: EditingSession
    let center: ColumnAddress
    let preview: () -> Void
    @State private var review: QuarantineReview
    @State private var copying = false

    init(editing: EditingSession,center: ColumnAddress,preview: @escaping () -> Void) {
        self.editing = editing; self.center = center; self.preview = preview
        _review = State(initialValue: QuarantineReview(worker: editing.files))
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text(summary).font(Appearance.note)
            if review.canGoBack || review.canGoForward { HStack {
                IconActionButton("chevron.left",title:"Previous records",detail:"Show the previous page of unreadable records. World data stays unchanged.") { review.previousPage() }.disabled(!review.canGoBack)
                IconActionButton("chevron.right",title:"Next records",detail:"Show the next page of unreadable records. World data stays unchanged.") { review.nextPage() }.disabled(!review.canGoForward)
            } }
            HStack(alignment: .top,spacing: 8) {
                ScrollView {
                    LazyVStack(alignment: .leading,spacing: 4) {
                        ForEach(review.query?.entries ?? []) { entry in
                            Button {
                                review.chosen = entry; review.expanded = []
                            } label: {
                                Text(entry.id).font(Appearance.note).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity,alignment: .leading).padding(4)
                            }.buttonStyle(PixelButtonStyle(selected: review.chosen?.id == entry.id))
                                .hoverHint(entry.id+" · "+entry.record.reason)
                        }
                    }
                }.frame(width: 224)
                if let entry = review.chosen {
                    VStack(alignment: .leading,spacing: 8) {
                        Text(entry.record.reason).textSelection(.enabled)
                        if let point = entry.record.position { PositionCoordinates(position: SIMD3(Double(point.x),Double(point.y),Double(point.z)),integral: true) }
                        else { Text("Position unavailable; this record is shown at its source chunk.").font(Appearance.note) }
                        ScrollView {
                            LazyVStack(alignment: .leading,spacing: 2) {
                                ForEach(review.rows) { row in
                                    HStack {
                                        if row.childCount != nil {
                                            IconActionButton(review.expanded.contains(row.path) ? "chevron.down" : "chevron.right",title: review.expanded.contains(row.path) ? "Collapse NBT value" : "Expand NBT value",detail: "Show or hide this value's children inside the preserved raw record. The record stays unchanged.") {
                                                if review.expanded.contains(row.path) { review.expanded.remove(row.path) }
                                                else { review.expanded.insert(row.path) }
                                            }
                                        }
                                        Text(row.label).lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text(row.summary).lineLimit(1).hoverHint(row.summary)
                                    }.font(Appearance.note).padding(.leading,CGFloat(max(0,row.depth-1))*12)
                                        .hoverHint(row.pathText+" · "+NBTOutline.typeName(row.tag))
                                }
                            }.textSelection(.enabled)
                        }.frame(maxHeight: .infinity)
                        DisclosureGroup("Raw NBT bytes · \(entry.record.payload.count.formatted()) bytes") {
                            ScrollView {
                                Text(review.raw).font(.system(size: 10,design: .monospaced)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity,alignment: .leading)
                            }.frame(height: 96)
                            if entry.record.payload.count > 65536 { Text("Showing the first 64 KiB; Copy raw NBT includes every byte.").font(Appearance.note) }
                            IconActionButton("doc.on.doc",title:"Copy raw NBT as Base64",detail:"Copy the preserved raw NBT bytes as Base64. The source record stays unchanged.") {
                                copying = true
                                Task {
                                    defer { copying = false }
                                    if let text = try? await review.rawBase64() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text,forType: .string) }
                                }
                            }.disabled(copying)
                        }
                        Text(entry.record.removalDescription).font(Appearance.note)
                        IconActionButton("trash",title:"Preview removal",detail:"Preview removing this unreadable record. Apply accepts the removal; Save writes it. The raw bytes remain available for review before acceptance.") {
                            editing.acceptProposal(.quarantineRemoval(entry)); preview()
                        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil || editing.playerPreview || editing.brushModel.strokeActive)
                    }.frame(maxWidth: .infinity,alignment: .leading)
                } else {
                    Text(review.loading ? "Reading nearby records…" : "No unreadable records nearby.").frame(maxWidth: .infinity,alignment: .leading)
                }
            }.frame(height: 320)
            if !review.problem.isEmpty { Text(review.problem).font(Appearance.note).lineLimit(2).hoverHint(review.problem) }
        }
        .task(id: review.offset) { await review.load(document: editing.document,center: center) }
        .task(id: InspectionRequest(record: review.chosen?.record,expanded: review.expanded)) { await review.inspect() }
    }

    private var summary: String {
        guard let query = review.query else { return "Reading 9 columns around chunk \(center.x), \(center.z)…" }
        return "Showing \(query.entries.isEmpty ? 0 : review.offset+1)–\(review.offset+query.entries.count) of \(query.total.formatted()) records in \(query.columns) nearby columns. Move to another chunk and reopen Issues to review that area."
    }

    private struct InspectionRequest: Equatable {
        let record: QuarantinedRecord?
        let expanded: Set<[NBTPath.Component]>
    }
}
