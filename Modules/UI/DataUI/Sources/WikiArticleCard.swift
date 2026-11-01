import Assets
import PixelUI
import SwiftUI

package struct WikiArticleCard: View {
    package let page: WikiLibrary.Page
    package let library: WikiLibrary
    package let materials: MaterialLibrary?
    package let details: Bool
    package let open: (String) -> Void
    package let openResource: (WikiSchema.Resource) -> Void
    package let showDetails: () -> Void

    package init(page: WikiLibrary.Page,library: WikiLibrary,materials: MaterialLibrary?,details: Bool = false,open: @escaping (String) -> Void,openResource: @escaping (WikiSchema.Resource) -> Void,showDetails: @escaping () -> Void) {
        self.page = page; self.library = library; self.materials = materials; self.details = details
        self.open = open; self.openResource = openResource; self.showDetails = showDetails
    }

    package var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text(page.name+(details ? " · Details" : "")).font(Appearance.body.weight(.semibold)).fixedSize(horizontal: false,vertical: true)
                .hoverHint(page.resource?.resourceID ?? page.article.identity.articleID)
            if details { secondary }
            else {
                HStack(alignment: .top,spacing: 12) {
                    WikiPreview(preview: page.preview,name: page.name,materials: materials)
                    prose(page.article.summary).frame(maxWidth: .infinity,alignment: .leading)
                }
                if page.article.identity.familyID != nil,let preview = page.resource ?? page.preview.resource ?? page.article.identity.resources.first {
                    let variants = page.article.identity.resources.filter { $0.kind == preview.kind }
                    PixelChoiceMenu(selection: Binding(get: { preview },set: { openResource($0) }),values: variants,label: {
                        library.manifest.record($0)?.name ?? $0.resourceID
                    }).hoverHint("Choose variant\nOpen the exact material, facts and recipe for this variant.")
                }
                if !page.facts.isEmpty {
                    VStack(alignment: .leading,spacing: 4) { ForEach(page.facts,id: \.id) { factRow($0) } }
                }
                if !page.obtaining.isEmpty {
                    VStack(alignment: .leading,spacing: 4) {
                        ForEach(Array(page.obtaining.enumerated()),id: \.offset) { _,method in
                            labelledProse(method.recipeRefs.isEmpty ? method.method : "Obtaining",method.summary)
                        }
                    }
                }
                if let recipe = page.recipes.first { WikiRecipeView(recipe: recipe,library: library,materials: materials,openResource: openResource) }
                Button("Details and sources",action: showDetails).font(Appearance.note)
                    .buttonStyle(PixelButtonStyle(expands: true))
                if !page.related.isEmpty {
                    VStack(alignment: .leading,spacing: 4) {
                        Text("Related").font(Appearance.body.weight(.semibold))
                        PixelActionLayout {
                            ForEach(page.related,id: \.articleID) { target in
                                let name = target.resource.flatMap { library.manifest.record($0)?.name } ?? library.title(for: target.articleID) ?? target.articleID
                                Button { if let resource = target.resource { openResource(resource) } else { open(target.articleID) } } label: {
                                    Text(name).font(Appearance.note).lineLimit(1)
                                }.buttonStyle(PixelButtonStyle()).hoverHint(name+"\n"+target.reason)
                            }
                        }.frame(maxWidth: .infinity,alignment: .center)
                    }
                }
            }
        }.frame(maxWidth: .infinity,alignment: .leading)
    }

    private var secondary: some View {
        VStack(alignment: .leading,spacing: 8) {
            ForEach(Array(page.article.details.enumerated()),id: \.offset) { _,section in
                VStack(alignment: .leading,spacing: 4) {
                    Text(section.title).font(Appearance.body.weight(.semibold)).fixedSize(horizontal: false,vertical: true)
                    ForEach(Array(section.paragraphs.enumerated()),id: \.offset) { _,paragraph in prose(paragraph) }
                }
            }
            ForEach(page.recipes.dropFirst(),id: \.recipeRef) { WikiRecipeView(recipe: $0,library: library,materials: materials,openResource: openResource) }
            VStack(alignment: .leading,spacing: 4) {
                Text("Reference").font(Appearance.body)
                prose("Java "+page.article.appliesTo.clientVersions.joined(separator: ", "))
                ForEach(page.article.appliesTo.differences,id: \.self) { prose($0) }
                if page.article.provenance.editorialState != .accepted { prose("Independent editorial review is pending.") }
            }
            VStack(alignment: .leading,spacing: 8) {
                Text("Sources and credits").font(Appearance.body)
                ForEach(Array(page.article.provenance.sources.enumerated()),id: \.offset) { _,source in
                    VStack(alignment: .leading,spacing: 4) {
                        if ["jar","zip"].contains(source.url.pathExtension.lowercased()) { prose(source.title) }
                        else {
                            Link(destination: source.url) {
                                Text(source.title).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                            }.buttonStyle(.plain).foregroundStyle(Appearance.accent)
                                .hoverHint("Open source in browser\n"+source.url.absoluteString)
                        }
                        prose(source.attribution+" · "+source.license).foregroundStyle(Appearance.secondaryInk)
                        prose(source.revision).foregroundStyle(Appearance.secondaryInk)
                    }
                }
            }
        }
    }

    @ViewBuilder private func factRow(_ fact: WikiSchema.Fact) -> some View {
        if let number = fact.value.number {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline,spacing: 8) {
                    Text(fact.title).foregroundStyle(Appearance.secondaryInk).fixedSize()
                    Spacer(minLength: 0)
                    numberValue(number,unit: fact.value.unit).fixedSize()
                }
                VStack(alignment: .leading,spacing: 2) {
                    Text(fact.title).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false,vertical: true)
                    numberValue(number,unit: fact.value.unit)
                }
            }.font(Appearance.note).accessibilityElement(children: .combine)
        } else { labelledProse(fact.title,fact.value.text ?? "") }
    }

    @ViewBuilder private func numberValue(_ number: Double,unit: String?) -> some View {
        if unit == "HP" {
            HStack(spacing: 4) {
                ActionIcon("heart.fill",gameArtwork: true).foregroundStyle(.red).frame(width: 14,height: 14)
                Text(EntityHealthRow.hearts(number,maximum: nil)+" hearts · "+String(format: "%g HP",number))
            }
        } else { Text(String(format: "%g",number)+" "+(unit ?? "")).textSelection(.enabled) }
    }

    private func labelledProse(_ title: String,_ text: String) -> some View {
        Text("\(Text(title+": ").foregroundStyle(Appearance.secondaryInk))\(text)")
            .font(Appearance.note).fixedSize(horizontal: false,vertical: true).textSelection(.enabled)
    }

    private func prose(_ text: String) -> some View {
        Text(text).font(Appearance.note).fixedSize(horizontal: false,vertical: true).textSelection(.enabled)
    }
}

private struct WikiPreview: View {
    let preview: WikiSchema.Preview
    let name: String
    let materials: MaterialLibrary?
    @State private var model = CatalogPreview()
    private struct Request: Equatable { let resource: WikiSchema.Resource?; let materials: Data?; let presentation: String }
    private var matches: Bool {
        preview.resource.map { model.matches($0.resourceID,kind: $0.kind.rawValue,materials: materials) } ?? false
    }
    private var status: String {
        if preview.presentation == .unavailable { return preview.blocker ?? "Preview unavailable." }
        if materials == nil { return "Choose a Minecraft client for the preview." }
        if preview.presentation == .icon { return "2D icon from local Minecraft resources." }
        if !matches || model.running { return "Preparing the local 3D model." }
        return model.isModel ? "3D model rendered from local Minecraft resources." : "No supported local 3D model is available."
    }

    var body: some View {
        Group {
            if let resource = preview.resource,materials != nil,preview.presentation != .unavailable {
                if preview.presentation == .icon {
                    ResourceIcon(resource.resourceID,kind: resource.kind.rawValue,materials: materials,side: 96)
                } else if !matches || model.running { ProgressView().controlSize(.small) }
                else if model.frames.isEmpty { Text("Preview unavailable").font(Appearance.note).multilineTextAlignment(.center) }
                else {
                    CatalogThumbnail(image: model.frames.first,name: name,kind: resource.kind.rawValue,identifier: resource.resourceID)
                }
            } else { Text(preview.blocker ?? "Choose a Minecraft client for the preview.").font(Appearance.note).multilineTextAlignment(.center) }
        }.frame(width: 104,height: 104).padding(4).background(Appearance.input).border(Appearance.muted)
            .accessibilityElement(children: .ignore).accessibilityLabel(name+" · Resource preview")
            .hoverHint(name+" preview\n"+status)
            .task(id: Request(resource: preview.resource,materials: materials?.fingerprint,presentation: preview.presentation.rawValue)) {
                guard preview.presentation == .model,let resource = preview.resource else { return }
                await model.load(resource.resourceID,kind: resource.kind.rawValue,materials: materials,motion: false,views: 1,side: 224)
            }
    }
}
