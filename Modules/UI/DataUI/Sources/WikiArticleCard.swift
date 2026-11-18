import Assets
import PixelUI
import SwiftUI

package struct WikiArticleCard: View {
    package let page: WikiLibrary.Page
    package let library: WikiLibrary
    package let materials: MaterialLibrary?
    package let open: (String) -> Void
    package let openResource: (WikiSchema.Resource) -> Void
    private let modelPreview: AnyView?
    private let supplement: AnyView?

    package init(
        page: WikiLibrary.Page, library: WikiLibrary, materials: MaterialLibrary?, open: @escaping (String) -> Void,
        openResource: @escaping (WikiSchema.Resource) -> Void, modelPreview: AnyView? = nil, supplement: AnyView? = nil
    ) {
        self.page = page
        self.library = library
        self.materials = materials
        self.open = open
        self.openResource = openResource
        self.modelPreview = modelPreview
        self.supplement = supplement
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let resource = page.resource ?? page.preview.resource {
                    ResourceIcon(resource.resourceID, kind: resource.kind.rawValue, materials: materials, side: 32)
                        .hoverHint(page.name + " icon\nThe static local resource icon.")
                }
                Text(page.name).font(Appearance.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    .hoverHint(page.resource?.resourceID ?? page.article.identity.articleID)
            }
            if let modelPreview { modelPreview } else if page.preview.presentation == .unavailable, let blocker = page.preview.blocker { prose(blocker) }
            if let summary = page.summary { prose(summary) }
            if !page.facts.isEmpty {
                VStack(alignment: .leading, spacing: 4) { ForEach(page.facts, id: \.id) { factRow($0) } }
            }
            if !page.obtaining.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(page.obtaining.enumerated()), id: \.offset) { _, method in
                        labelledProse(method.recipeRefs.isEmpty ? method.method : "Obtaining", method.summary)
                    }
                }
            }
            if let supplement { supplement }
            if let overview = page.overview {
                Text(page.article.identity.name + " overview").font(Appearance.body.weight(.semibold))
                prose(overview)
            }
            ForEach(Array(page.article.details.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 4) {
                    Text(section.title).font(Appearance.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in prose(paragraph) }
                }
            }
            ForEach(page.recipes, id: \.recipeRef) {
                WikiRecipeView(recipe: $0, library: library, materials: materials, openResource: openResource)
            }
            if !page.related.isEmpty {
                Text("Related").font(Appearance.body.weight(.semibold))
                PixelActionLayout {
                    ForEach(page.related, id: \.articleID) { target in
                        let name = target.resource.flatMap { library.manifest.record($0)?.name } ?? library.title(for: target.articleID) ?? target.articleID
                        Button {
                            if let resource = target.resource { openResource(resource) } else { open(target.articleID) }
                        } label: {
                            Text(name).font(Appearance.note).lineLimit(1)
                        }.buttonStyle(PixelButtonStyle()).hoverHint(name + "\n" + target.reason)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            DisclosureGroup("Sources and credits") {
                sources
            }.font(Appearance.note)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reference").font(Appearance.body)
                prose("Java " + page.article.appliesTo.clientVersions.joined(separator: ", "))
                ForEach(page.article.appliesTo.differences, id: \.self) { prose($0) }
                if page.article.provenance.editorialState != .accepted { prose("Independent editorial review is pending.") }
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(page.article.provenance.sources.enumerated()), id: \.offset) { _, source in
                    VStack(alignment: .leading, spacing: 4) {
                        if ["jar", "zip"].contains(source.url.pathExtension.lowercased()) {
                            prose(source.title)
                        } else {
                            Link(destination: source.url) {
                                Text(source.title).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                            }.buttonStyle(.plain).foregroundStyle(Appearance.accent)
                                .hoverHint("Open source in browser\n" + source.url.absoluteString)
                        }
                        prose(source.attribution + " · " + source.license).foregroundStyle(Appearance.secondaryInk)
                        prose(source.revision).foregroundStyle(Appearance.secondaryInk)
                    }
                }
            }
        }
    }

    private func factRow(_ fact: WikiSchema.Fact) -> some View {
        ReferenceFactRow(fact.title) {
            if let number = fact.value.number { numberValue(number, unit: fact.value.unit) } else { Text(fact.value.text ?? "") }
        }
    }

    @ViewBuilder private func numberValue(_ number: Double, unit: String?) -> some View {
        if unit == "HP" {
            HStack(spacing: 4) {
                ActionIcon("heart.fill", gameArtwork: true).foregroundStyle(.red).frame(width: 14, height: 14)
                Text(EntityHealthRow.hearts(number, maximum: nil) + " hearts · " + String(format: "%g HP", number))
            }
        } else {
            Text(String(format: "%g", number) + " " + (unit ?? ""))
        }
    }

    private func labelledProse(_ title: String, _ text: String) -> some View {
        Text("\(Text(title+": ").foregroundStyle(Appearance.secondaryInk))\(text)")
            .font(Appearance.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private func prose(_ text: String) -> some View {
        Text(text).font(Appearance.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}
