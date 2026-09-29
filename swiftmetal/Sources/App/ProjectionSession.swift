import Foundation
import CoreGraphics

@MainActor final class ProjectionSession: ObservableObject {
    struct Request: Equatable {
        let selection: BlockSelection
        let shape: SelectionShape
        let cells: Set<BlockPosition>?
    }

    @Published var shown = UserDefaults.standard.object(forKey: "projectionsShown") as? Bool ?? true {
        didSet { UserDefaults.standard.set(shown,forKey: "projectionsShown"); refresh() }
    }
    @Published var layers = ProjectionLayers(rawValue: UserDefaults.standard.object(forKey: "projectionLayers") as? Int ?? ProjectionLayers.volumes.union(.ground).rawValue) {
        didSet { UserDefaults.standard.set(layers.rawValue,forKey: "projectionLayers"); refresh() }
    }
    @Published var coloring = ProjectionColoring(rawValue: UserDefaults.standard.string(forKey: "projectionColoring") ?? "") ?? .blocks {
        didSet { UserDefaults.standard.set(coloring.rawValue,forKey: "projectionColoring"); refresh() }
    }
    @Published private(set) var sheet: ProjectionSheet?
    @Published private(set) var images: [CGImage] = []
    @Published private(set) var status = "Select an area to see it from six sides."
    @Published private(set) var running = false
    var materials: MaterialLibrary? { didSet { refresh() } }
    private let document: WorldDocument
    private let pool = WorkPool(name: "Selection projections",count: 1)
    private var request: Request?
    private var revision: UInt64?
    private var task: Task<Void,Never>?
    private var ticket = 0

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

    private func refresh() {
        task?.cancel(); ticket += 1
        guard shown,let request else {
            running = false; sheet = nil; images = []
            status = "Select an area to see it from six sides."
            return
        }
        guard request.selection.volume <= SelectionProjections.cellLimit else {
            running = false; sheet = nil; images = []
            status = "Projections show up to \(SelectionProjections.cellLimit.formatted()) blocks; this selection has \(request.selection.volume.formatted())."
            return
        }
        let ticket = ticket,document = document,pool = pool,layers = layers,coloring = coloring,materials = materials
        running = true
        task = Task {
            defer { if ticket == self.ticket { running = false } }
            do {
                try await Task.sleep(for: .milliseconds(120))
                let raw = try await document.copy(request.selection,id: UUID())
                let sheet = try await pool.run {
                    let value = try raw.filtered(in: request.selection,shape: request.shape,cells: request.cells)
                    return try SelectionProjections.render(value,origin: request.selection.lower,materials: materials,coloring: coloring,layers: layers)
                }
                guard ticket == self.ticket else { return }
                self.sheet = sheet
                images = sheet.views.compactMap(Self.image)
                status = Self.summary(sheet)
            } catch is CancellationError {
            } catch {
                guard ticket == self.ticket else { return }
                sheet = nil; images = []; status = error.localizedDescription
            }
        }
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
