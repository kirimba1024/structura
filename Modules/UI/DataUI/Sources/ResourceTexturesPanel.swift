import AppKit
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
    package let export: ((ResourceTexture) -> Void)?
    @State private var textures: [ResourceTexture] = []
    @State private var message = ""
    @State private var loading = false
    @State private var requestID = UUID()

    package init(states: [BlockState] = [],items: [String] = [],entity: WorldEntity? = nil,materials: MaterialLibrary?,failed: ((Error) -> Void)? = nil,export: ((ResourceTexture) -> Void)? = nil) {
        self.states = states; self.items = items; self.entity = entity; self.materials = materials; self.failed = failed; self.export = export
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid*2) {
            if loading { ProgressView().controlSize(.small).accessibilityLabel("Reading original textures") }
            if !message.isEmpty { Text(message).font(Appearance.note).fixedSize(horizontal: false,vertical: true) }
            ForEach(textures) { texture in TextureInspector(texture: texture,export: export) }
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

private struct TextureInspector: View {
    let texture: ResourceTexture
    let export: ((ResourceTexture) -> Void)?
    @State private var pixel: TexturePixel?
    @State private var copied = ""

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                IconActionButton("square.and.arrow.down",title: "Save original PNG",detail: "Export the original image, including transparency and animation frames, at its original resolution.",enabled: export != nil) { export?(texture) }
                IconActionButton("doc.on.doc",title: "Copy image",detail: "Copy the original PNG to the clipboard.") { copy(texture.png,type: .png,message: "Image copied") }
                IconActionButton("eyedropper",title: "Copy pixel color",detail: "Hover over the image, then copy the last sampled color as hexadecimal RGBA.",enabled: pixel != nil) {
                    if let pixel { copy(Data(pixel.hex.utf8),type: .string,message: "Color copied") }
                }
                IconActionButton("link",title: "Copy resource path",detail: texture.id) { copy(Data(texture.id.utf8),type: .string,message: "Path copied") }
                Spacer(minLength: 0)
                Text("\(texture.image.width) × \(texture.image.height)").font(.system(size: 10,design: .monospaced)).foregroundStyle(Appearance.secondaryInk)
                    .hoverHint("Original size · pixels")
            }
            Image(decorative: texture.image,scale: 1).resizable().interpolation(.none).scaledToFit()
                .frame(maxWidth: .infinity,maxHeight: 224).background(Appearance.highlight).border(Appearance.muted)
                .overlay {
                    GeometryReader { geometry in
                        Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                copied = ""
                                if let sample = TexturePixel.read(texture,at: point,in: geometry.size) { pixel = sample }
                            case .ended: break
                            }
                        }
                    }
                }
            HStack(spacing: 6) {
                if let pixel {
                    Rectangle().fill(Color(.sRGB,red: Double(pixel.rgba.x)/255,green: Double(pixel.rgba.y)/255,blue: Double(pixel.rgba.z)/255,opacity: Double(pixel.rgba.w)/255))
                        .frame(width: 12,height: 12).border(Appearance.muted)
                    Text(copied.isEmpty ? "\(pixel.x), \(pixel.y) · \(pixel.hex)" : copied)
                        .hoverHint("Pixel · X, Y from top left · RGBA\n\(pixel.rgba.x), \(pixel.rgba.y), \(pixel.rgba.z), \(pixel.rgba.w)")
                } else { Text(copied.isEmpty ? "Hover for pixel color" : copied) }
            }.font(.system(size: 10,design: .monospaced)).frame(height: 16).foregroundStyle(Appearance.secondaryInk)
            Text(texture.id).font(.system(size: 10,design: .monospaced)).lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled).hoverHint(texture.id)
        }
    }

    private func copy(_ data: Data,type: NSPasteboard.PasteboardType,message: String) {
        let board = NSPasteboard.general
        board.clearContents()
        copied = board.setData(data,forType: type) ? message : "Could not copy"
    }
}
