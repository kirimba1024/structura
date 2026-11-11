import Assets
import Foundation
import PixelUI
import SwiftUI

package struct ResourceReferencePreview: View {
    private let entry: ResourceGuide.Entry
    private let materials: MaterialLibrary?
    private let resourceKind: String?
    @Bindable private var preview: CatalogPreview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var matches: Bool { preview.matches(entry.id, kind: kind, materials: materials) }
    private var loading: Bool { preview.running || !matches }
    private struct Request: Equatable {
        let id: String
        let kind: String
        let materials: Data?
        let motion: Bool
    }

    private var kind: String {
        resourceKind
            ?? (entry.kinds.contains("block") ? "block" : entry.kinds.contains("entity") ? "entity" : entry.kinds.contains("effect") ? "effect" : "item")
    }
    private var modelHint: String {
        if loading { return "3D overview\nPreparing the local model. The saved object stays unchanged." }
        if let problem = preview.problem { return "Preview failed\n" + problem }
        if !preview.isModel {
            return
                "3D overview\nNo supported local model is available for this resource. The 2D icon identifies its type; actual contents belong to each saved instance."
        }
        return reduceMotion
            ? "3D overview\nAutomatic rotation is off because Reduce Motion is enabled."
            : "3D overview\nThe local model rotates automatically. The saved object stays unchanged."
    }

    package var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 4) {
                Text("2D icon").font(Appearance.note).frame(height: 16).accessibilityHidden(true)
                ResourceIcon(entry.id, kind: kind, materials: materials, side: 64).padding(4)
                    .background(Appearance.input).border(Appearance.muted)
                    .hoverHint("2D icon\nThe static Minecraft icon for " + entry.name + ".")
            }.accessibilityElement(children: .ignore).accessibilityLabel(entry.name + " · 2D icon")
            if kind != "effect" {
                VStack(spacing: 4) {
                    Text("3D model").font(Appearance.note).frame(height: 16).accessibilityHidden(true)
                    Group {
                        if matches, preview.isModel || preview.problem != nil {
                            CatalogThumbnail(
                                image: preview.frames.first, name: entry.name, frames: preview.frames, kind: kind, identifier: entry.id,
                                problem: preview.problem)
                        } else if loading {
                            Color.clear
                        } else {
                            Text("No model").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                        }
                    }.frame(width: 64, height: 64).padding(4).background(Appearance.input).border(Appearance.muted)
                        .overlay {
                            if loading, !matches || preview.frames.isEmpty { ProgressView().controlSize(.mini).padding(4).background(Appearance.input) }
                        }
                        .hoverHint(modelHint)
                }.accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        entry.name
                            + (loading
                                ? " · Preparing 3D model" : preview.problem != nil ? " · Preview failed" : !preview.isModel ? " · No 3D model" : " · 3D model"))
            }
        }.frame(width: kind == "effect" ? 72 : 152, height: 92, alignment: .topLeading).foregroundStyle(Appearance.ink)
            .task(id: Request(id: entry.id, kind: kind, materials: materials?.fingerprint, motion: !reduceMotion)) {
                await preview.load(kind == "effect" ? nil : entry.id, kind: kind, materials: materials, motion: !reduceMotion, views: 1, side: 128)
            }
    }

    package init(entry: ResourceGuide.Entry, materials: MaterialLibrary?, preview: CatalogPreview, kind: String? = nil) {
        self.entry = entry
        self.materials = materials
        self.preview = preview
        self.resourceKind = kind
    }
}
