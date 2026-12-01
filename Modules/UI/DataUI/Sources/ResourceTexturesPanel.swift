import AppKit
import Assets
import Concurrency
import Document
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

package struct ResourceTexturesPanel: View {
    private static let pool = WorkPool.inventory
    private struct Request: Equatable {
        let states: [BlockState]
        let items: [String]
        let entity: WorldEntity?
        let entityIdentifier: String?
        let materials: Data?
        let archives: [URL]
    }
    package let states: [BlockState]
    package let items: [String]
    package let entity: WorldEntity?
    package let entityIdentifier: String?
    package let materials: MaterialLibrary?
    package let failed: ((Error) -> Void)?
    package let export: ((ResourceTexture) -> Void)?
    @State private var textures: [ResourceTexture] = []
    @State private var message = ""
    @State private var loading = false
    @State private var requestID = UUID()

    package init(
        states: [BlockState] = [], items: [String] = [], entity: WorldEntity? = nil, entityIdentifier: String? = nil, materials: MaterialLibrary?,
        failed: ((Error) -> Void)? = nil, export: ((ResourceTexture) -> Void)? = nil
    ) {
        self.states = states
        self.items = items
        self.entity = entity
        self.entityIdentifier = entityIdentifier
        self.materials = materials
        self.failed = failed
        self.export = export
    }

    package init(
        reference entry: ResourceGuide.Entry, entity: WorldEntity? = nil, materials: MaterialLibrary?, failed: ((Error) -> Void)? = nil,
        export: ((ResourceTexture) -> Void)? = nil
    ) {
        let block = entry.kinds.contains("block")
        let item = entry.kinds.contains("item") && !block
        self.init(
            states: block ? [BlockState(name: entry.id, properties: [:])] : [], items: item ? [entry.id] : [], entity: entity,
            entityIdentifier: !block && !item && entry.kinds.contains("entity") ? entry.id : nil, materials: materials, failed: failed, export: export)
    }

    package nonisolated static func read(
        states: [BlockState] = [], items: [String] = [], entity: WorldEntity? = nil, entityIdentifier: String? = nil, materials: MaterialLibrary,
        check: @Sendable () throws -> Void = {}
    ) throws -> [ResourceTexture] {
        try check()
        guard !states.isEmpty || !items.isEmpty || entity != nil || entityIdentifier != nil else { return [] }
        var names = Set<String>()
        for state in states {
            try check()
            names.formUnion(try ResourceTextureNames.block(state, materials: materials))
        }
        for item in items {
            try check()
            names.formUnion(ResourceTextureNames.item(item, materials: materials))
        }
        if let entity {
            names.formUnion(ResourceTextureNames.entity(entity, materials: materials))
        } else if let identifier = entityIdentifier {
            let value = try IndividualTemplate.create(kind: .entity, identifier: identifier, dataVersion: MinecraftTarget.dataVersion).clipboard()
            guard let sample = try WorldEntity.read(.list(type: 10, value.entities ?? [])).first else {
                throw WorldError.invalid("Cannot determine a default texture variant for " + identifier + ".")
            }
            let selected = ResourceTextureNames.entity(sample, materials: materials)
            guard !selected.isEmpty else { throw WorldError.invalid("Default textures are unavailable for " + identifier + ".") }
            names.formUnion(selected)
        }
        return try ResourceTexture.load(names, archives: materials.sourceArchives, check: check)
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            if entity == nil, entityIdentifier != nil { Text("Default variant").font(Appearance.note).foregroundStyle(Appearance.secondaryInk) }
            if loading { ProgressView().controlSize(.small).accessibilityLabel("Reading original textures") }
            if !message.isEmpty { Text(message).font(Appearance.note).fixedSize(horizontal: false, vertical: true) }
            PagedRows(count: textures.count, pageSize: 1, subject: "textures") { index in
                let texture = textures[index]
                TextureInspector(texture: texture, export: export).id(texture.id)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .task(
                id: Request(
                    states: states, items: items, entity: entity, entityIdentifier: entityIdentifier, materials: materials?.fingerprint,
                    archives: materials?.sourceArchives ?? [])
            ) {
                let ticket = UUID()
                requestID = ticket
                textures = []
                message = ""
                loading = true
                defer { if requestID == ticket { loading = false } }
                guard !states.isEmpty || !items.isEmpty || entity != nil || entityIdentifier != nil else {
                    message = "Choose a block, item or entity to inspect its original textures."
                    return
                }
                guard let materials, !materials.sourceArchives.isEmpty else {
                    message = "Choose a Minecraft client or resource pack to inspect its textures."
                    return
                }
                do {
                    let selectedStates = states
                    let selectedItems = items
                    let selectedEntity = entity
                    let selectedIdentifier = entityIdentifier
                    let result = try await Self.pool.runCancellable { check in
                        try Self.read(
                            states: selectedStates, items: selectedItems, entity: selectedEntity, entityIdentifier: selectedIdentifier, materials: materials,
                            check: check)
                    }
                    try Task.checkCancellation()
                    textures = result
                    if result.isEmpty { message = "No original textures are available for this selection." }
                } catch is CancellationError {} catch {
                    guard !Task.isCancelled else { return }
                    message = error.localizedDescription
                    failed?(error)
                }
            }
    }
}

private struct TextureInspector: View {
    let texture: ResourceTexture
    let export: ((ResourceTexture) -> Void)?
    @State private var pixel: TexturePixel?
    @State private var copied = ""
    @State private var pinned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                IconActionButton(
                    "structura.save", title: "Save original PNG",
                    detail: "Export the original image, including transparency and animation frames, at its original resolution.", enabled: export != nil
                ) { export?(texture) }
                IconActionButton("doc.on.doc", title: "Copy image", detail: "Copy the original PNG to the clipboard.") {
                    copy(texture.png, type: .png, message: "Image copied")
                }
                IconActionButton(
                    "eyedropper", title: "Copy pixel color", detail: "Click the image to pin a pixel, then copy its hexadecimal RGBA color.",
                    enabled: pixel != nil
                ) {
                    if let pixel { copy(Data(pixel.hex.utf8), type: .string, message: "Color copied") }
                }
                IconActionButton("link", title: "Copy resource path", detail: texture.id) { copy(Data(texture.id.utf8), type: .string, message: "Path copied") }
                IconActionButton(
                    pinned ? "pin.fill" : "pin", title: pinned ? "Unpin pixel" : "Pin sampled pixel",
                    detail: pinned ? "Let the pointer sample colors again." : "Keep this pixel selected while the pointer moves.", enabled: pixel != nil,
                    selected: pinned
                ) { pinned.toggle() }
                Spacer(minLength: 0)
                Text("\(texture.image.width) × \(texture.image.height)").font(Appearance.note.monospaced()).foregroundStyle(Appearance.secondaryInk)
                    .hoverHint("Original size · pixels")
            }
            Image(decorative: texture.image, scale: 1).resizable().interpolation(.none).scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 224).background(Appearance.highlight).border(Appearance.muted)
                .overlay {
                    GeometryReader { geometry in
                        Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                guard !pinned, let sample = TexturePixel.read(texture, at: point, in: geometry.size), sample != pixel else { return }
                                pixel = sample
                                if !copied.isEmpty { copied = "" }
                            case .ended: break
                            }
                        }.gesture(
                            SpatialTapGesture().onEnded { event in
                                if let sample = TexturePixel.read(texture, at: event.location, in: geometry.size) {
                                    pixel = sample
                                    pinned = true
                                    copied = ""
                                }
                            })
                        if pinned, let pixel {
                            let scale = min(geometry.size.width / CGFloat(texture.image.width), geometry.size.height / CGFloat(texture.image.height))
                            Rectangle().stroke(.black, lineWidth: 3).overlay { Rectangle().stroke(.white, lineWidth: 1) }
                                .frame(width: max(4, scale), height: max(4, scale))
                                .position(
                                    x: (geometry.size.width - CGFloat(texture.image.width) * scale) / 2 + (CGFloat(pixel.x) + 0.5) * scale,
                                    y: (geometry.size.height - CGFloat(texture.image.height) * scale) / 2 + (CGFloat(pixel.y) + 0.5) * scale
                                )
                                .allowsHitTesting(false)
                        }
                    }
                }.hoverHint("Texture pixels\nHover to sample. Click to pin a pixel; click another to move the selection. The eyedropper copies the color.")
            HStack(spacing: 6) {
                if let pixel {
                    Rectangle().fill(
                        Color(
                            .sRGB, red: Double(pixel.rgba.x) / 255, green: Double(pixel.rgba.y) / 255, blue: Double(pixel.rgba.z) / 255,
                            opacity: Double(pixel.rgba.w) / 255)
                    )
                    .frame(width: 12, height: 12).border(Appearance.muted)
                    Text("\(pixel.x), \(pixel.y) · \(pixel.hex)").textSelection(.enabled)
                        .hoverHint(
                            "Pixel · X, Y from top left · RGBA\n\(pixel.rgba.x), \(pixel.rgba.y), \(pixel.rgba.z), \(pixel.rgba.w)"
                                + (copied.isEmpty ? "" : "\n" + copied))
                    if pinned { ActionIcon("pin.fill").accessibilityLabel("Pinned pixel") }
                    if !copied.isEmpty { ActionIcon("checkmark").accessibilityLabel(copied).hoverHint(copied) }
                } else {
                    Text(copied.isEmpty ? "Hover for pixel color" : copied)
                }
            }.font(Appearance.note.monospaced()).frame(minHeight: 16).foregroundStyle(Appearance.secondaryInk)
            Text(texture.id).font(Appearance.note.monospaced()).lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled).hoverHint(texture.id)
        }
    }

    private func copy(_ data: Data, type: NSPasteboard.PasteboardType, message: String) {
        let board = NSPasteboard.general
        board.clearContents()
        copied = board.setData(data, forType: type) ? message : "Could not copy"
    }
}
