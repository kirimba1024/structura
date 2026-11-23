import AppKit

@MainActor package enum CustomActionArtwork {
    package static func image(_ symbol: String) -> NSImage? { images[symbol] }

    private static let images: [String: NSImage] = [
        "cursorarrow": "tool-select"
    ].compactMapValues { name in
        guard let url = PixelUI.bundle.url(forResource: name, withExtension: "png", subdirectory: "CommandArt/custom"),
            let data = try? Data(contentsOf: url), let regular = NSBitmapImageRep(data: data)
        else { return nil }
        let size = NSSize(width: regular.pixelsWide, height: regular.pixelsHigh)
        regular.size = size
        let image = NSImage(size: size)
        image.addRepresentation(regular)
        if let url = PixelUI.bundle.url(forResource: name + "@2x", withExtension: "png", subdirectory: "CommandArt/custom"),
            let data = try? Data(contentsOf: url), let retina = NSBitmapImageRep(data: data)
        {
            retina.size = size
            image.addRepresentation(retina)
        }
        return image
    }
}
