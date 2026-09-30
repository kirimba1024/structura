import Foundation
import CoreGraphics

enum SelectionViewMode: String, CaseIterable, Sendable {
    case model = "3D", sides = "Six sides"
}

@MainActor final class ProjectionSession: ObservableObject {
    struct Request: Equatable {
        let selection: BlockSelection
        let shape: SelectionShape
        let cells: Set<BlockPosition>?
        var thickness = 1
    }

    @Published var shown = UserDefaults.standard.object(forKey: "projectionsShown") as? Bool ?? true {
        didSet { UserDefaults.standard.set(shown,forKey: "projectionsShown"); refresh() }
    }
    @Published var mode = SelectionViewMode(rawValue: UserDefaults.standard.string(forKey: "selectionViewMode") ?? "") ?? .model {
        didSet { UserDefaults.standard.set(mode.rawValue,forKey: "selectionViewMode"); refresh() }
    }
    @Published var layers = ProjectionLayers(rawValue: UserDefaults.standard.object(forKey: "projectionLayers") as? Int ?? ProjectionLayers.volumes.union(.ground).rawValue) {
        didSet { UserDefaults.standard.set(layers.rawValue,forKey: "projectionLayers"); refresh() }
    }
    @Published var coloring = ProjectionColoring(rawValue: UserDefaults.standard.string(forKey: "projectionColoring") ?? "") ?? .blocks {
        didSet { UserDefaults.standard.set(coloring.rawValue,forKey: "projectionColoring"); refresh() }
    }
    @Published private(set) var sheet: ProjectionSheet?
    @Published private(set) var images: [CGImage] = [] { didSet { enlarged = nil } }
    @Published private(set) var model: SelectionModel?
    @Published private(set) var modelRevision = 0
    @Published private(set) var status = "Select an area to see it from six sides."
    @Published private(set) var running = false
    var materials: MaterialLibrary? { didSet { refresh() } }
    private let document: WorldDocument
    private let pool = WorkPool(name: "Selection projections",count: 1)
    private var request: Request?
    private var revision: UInt64?
    private var task: Task<Void,Never>?
    private var ticket = 0
    private var shownMode: SelectionViewMode?
    private var enlarged: (factor: Int,images: [CGImage])?

    init(document: WorldDocument) { self.document = document }

    func update(_ request: Request?) {
        guard request != self.request else { return }
        self.request = request
        refresh()
    }

    func documentChanged(revision: UInt64) {
        guard revision != self.revision else { return }
        self.revision = revision
        refresh()
    }

    func waitUntilIdle() async { await task?.value }

    private func publish(model value: SelectionModel?) {
        model = value; modelRevision += 1
    }

    private func refresh() {
        task?.cancel(); ticket += 1
        guard shown,let request else {
            running = false; sheet = nil; images = []; if model != nil { publish(model: nil) }
            status = "Select an area to see it."
            return
        }
        let limit = mode == .model ? SelectionModel.cellLimit : SelectionProjections.cellLimit
        guard request.selection.volume <= limit else {
            running = false; sheet = nil; images = []; if model != nil { publish(model: nil) }
            status = "This view shows up to \(limit.formatted()) blocks; the selection has \(request.selection.volume.formatted())."
            return
        }
        let ticket = ticket,document = document,pool = pool,layers = layers,coloring = coloring,materials = materials,mode = mode
        if shownMode != mode { status = "" }
        running = true
        task = Task {
            defer { if ticket == self.ticket { running = false } }
            do {
                try await Task.sleep(for: .milliseconds(120))
                let raw = try await document.copy(request.selection,id: UUID())
                let value = try await pool.run { try raw.filtered(in: request.selection,shape: request.shape,cells: request.cells,thickness: request.thickness) }
                if mode == .model {
                    guard let materials else { return }
                    let built = try await pool.run { try SelectionModel.build(value,materials: materials) }
                    guard ticket == self.ticket else { return }
                    publish(model: built); shownMode = mode
                    status = built.faces == 0 ? "The selection has no visible blocks." : "\(built.faces.formatted()) faces · drag to turn, hover pauses"
                    return
                }
                let sheet = try await pool.run { try SelectionProjections.render(value,origin: request.selection.lower,materials: materials,coloring: coloring,layers: layers) }
                guard ticket == self.ticket else { return }
                self.sheet = sheet; shownMode = mode
                images = sheet.views.compactMap(Self.image)
                status = Self.summary(sheet)
            } catch is CancellationError {
            } catch {
                guard ticket == self.ticket else { return }
                sheet = nil; images = []; status = error.localizedDescription
            }
        }
    }

    func images(pixelsPerBlock factor: Int) -> [CGImage] {
        guard factor > 1 else { return images }
        if let enlarged,enlarged.factor == factor,enlarged.images.count == images.count { return enlarged.images }
        let result = images.map { Self.enlarge($0,by: factor) ?? $0 }
        enlarged = (factor,result)
        return result
    }

    private static func enlarge(_ image: CGImage,by factor: Int) -> CGImage? {
        guard let context = CGContext(data: nil,width: image.width*factor,height: image.height*factor,bitsPerComponent: 8,bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(image,in: CGRect(x: 0,y: 0,width: image.width*factor,height: image.height*factor))
        return context.makeImage()
    }

    private static func summary(_ sheet: ProjectionSheet) -> String {
        var parts: [String] = []
        if let radius = sheet.cavernRadius { parts.append("Cavern radius \(radius.formatted())") }
        if let ground = sheet.groundY { parts.append("ground Y \(ground)") }
        return parts.joined(separator: " · ")
    }

    private static func image(_ view: ProjectionView) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(view.pixels) as CFData) else { return nil }
        return CGImage(width: view.geometry.width,height: view.geometry.height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: view.geometry.width*4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),provider: provider,
                       decode: nil,shouldInterpolate: false,intent: .defaultIntent)
    }
}
