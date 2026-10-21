import Assets
import Concurrency
import Meshing
import PixelUI
import WorldModel
import SwiftUI

package struct ResourceTexturesPanel: View {
    private static let pool = WorkPool.inventory
    private struct Request: Equatable {
        let states: [BlockState]
        let items: [String]
        let entity: WorldEntity?
        let materials: Data?
        let archives: [URL]
    }
    package let states: [BlockState]
    package let items: [String]
    package let entity: WorldEntity?
    package let materials: MaterialLibrary?
    package let failed: ((Error) -> Void)?
    @State private var textures: [ResourceTexture] = []
    @State private var message = ""
    @State private var loading = false
    @State private var requestID = UUID()

    package init(states: [BlockState] = [],items: [String] = [],entity: WorldEntity? = nil,materials: MaterialLibrary?,failed: ((Error) -> Void)? = nil) {
        self.states = states; self.items = items; self.entity = entity; self.materials = materials; self.failed = failed
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid*2) {
            Text("Original textures").font(Appearance.body).frame(maxWidth: .infinity,minHeight: Appearance.controlHeight,alignment: .leading)
                .overlay(alignment: .trailing) { if loading { ProgressView().controlSize(.small) } }
            Text("Resource images, including their original size and layout.").font(Appearance.note).fixedSize(horizontal: false,vertical: true)
            if !message.isEmpty { Text(message).font(Appearance.note).fixedSize(horizontal: false,vertical: true) }
            ForEach(textures) { texture in
                VStack(alignment: .leading,spacing: Appearance.grid) {
                    Image(decorative: texture.image,scale: 1).resizable().interpolation(.none).scaledToFit()
                        .frame(maxWidth: .infinity,maxHeight: 224).background(Appearance.highlight).border(Appearance.muted)
                    Text(texture.id).font(.system(size: 10,design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false,vertical: true)
                    Text("\(texture.image.width) × \(texture.image.height) px").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                }
            }
        }.frame(maxWidth: .infinity,alignment: .leading)
            .task(id: Request(states: states,items: items,entity: entity,materials: materials?.fingerprint,archives: materials?.sourceArchives ?? [])) {
                let ticket = UUID(); requestID = ticket
                textures = []; message = ""; loading = true
                defer { if requestID == ticket { loading = false } }
                guard let materials,!materials.sourceArchives.isEmpty else { message = "Choose a Minecraft client or resource pack to inspect its textures."; return }
                do {
                    let selectedStates = states,selectedItems = items,selectedEntity = entity
                    let result = try await Self.pool.runCancellable { check in
                        var names = Set<String>()
                        for state in selectedStates { try check(); names.formUnion(ResourceTextureNames.block(state,materials: materials)) }
                        for item in selectedItems { try check(); names.formUnion(ResourceTextureNames.item(item,materials: materials)) }
                        if let entity = selectedEntity { names.formUnion(ResourceTextureNames.entity(entity,materials: materials)) }
                        return try ResourceTexture.load(names,archives: materials.sourceArchives,check: check)
                    }
                    try Task.checkCancellation()
                    textures = result
                    if result.isEmpty { message = "No original textures are available for this selection." }
                } catch is CancellationError { }
                catch {
                    guard !Task.isCancelled else { return }
                    message = error.localizedDescription; failed?(error)
                }
            }
    }
}
