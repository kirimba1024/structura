import Analysis
import Assets
import Concurrency
import Document
import Formats
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

package struct ResourceIcon: View {
    package let identifier: String
    package let kind: String?
    package let materials: MaterialLibrary?
    package let entity: WorldEntity?
    package let side: CGFloat
    @State private var image: CGImage?
    @State private var problem = ""
    @Environment(\.resourceIconFailure) private var failed
    private var request: ResourceIconImages.Key {
        let appearance = entity.flatMap { value in materials?.objects.flatMap { EntityIcons.key(value, models: $0) } }
        return ResourceIconImages.Key(
            identifier: identifier, kind: kind, appearance: appearance ?? "", content: appearance == nil ? entity?.data : nil,
            materials: materials?.fingerprint ?? Data())
    }

    package var body: some View {
        CatalogThumbnail(image: image, name: ObjectNames.display(identifier), kind: kind, identifier: identifier)
            .frame(width: side, height: side).accessibilityHidden(true)
            .overlay(alignment: .bottomTrailing) {
                if !problem.isEmpty {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 10)).foregroundStyle(.orange)
                        .help(problem).accessibilityLabel(problem)
                }
            }
            .task(id: request) {
                image = nil
                problem = ""
                guard let materials else { return }
                let key = request
                let entity = entity
                do {
                    let ready = try await ResourceIconImages.shared.image(key, cache: entity == nil || !key.appearance.isEmpty) {
                        if let entity { return try ResourcePreview.entity(entity, materials: materials) }
                        let identifier = (try? BlockState(identifier: key.identifier))?.name ?? key.identifier
                        return try ResourcePreview.catalog(identifier, kind: key.kind, materials: materials, dataVersion: MinecraftTarget.dataVersion)
                    }
                    guard !Task.isCancelled, request == key else { return }
                    image = ready
                } catch is CancellationError {} catch {
                    guard !Task.isCancelled, request == key else { return }
                    problem = "Unable to prepare \(identifier): \(error.localizedDescription)"
                    failed(identifier, error.localizedDescription)
                }
            }
    }

    package init(_ identifier: String, kind: String? = nil, materials: MaterialLibrary?, entity: WorldEntity? = nil, side: CGFloat = 24) {
        self.identifier = identifier
        self.kind = kind
        self.materials = materials
        self.entity = entity
        self.side = side
    }
}

private struct ResourceIconFailureKey: EnvironmentKey {
    static let defaultValue: @MainActor (String, String) -> Void = { _, _ in }
}

extension EnvironmentValues {
    package var resourceIconFailure: @MainActor (String, String) -> Void {
        get { self[ResourceIconFailureKey.self] }
        set { self[ResourceIconFailureKey.self] = newValue }
    }
}

@MainActor package final class ResourceIconImages {
    package struct Key: Hashable, Sendable {
        let identifier: String
        let kind: String?
        let appearance: String
        let content: NBT?
        let materials: Data
        package init(identifier: String, kind: String? = nil, appearance: String = "", content: NBT? = nil, materials: Data = Data()) {
            self.identifier = identifier
            self.kind = kind
            self.appearance = appearance
            self.content = content
            self.materials = materials
        }
    }
    private struct Entry {
        let image: CGImage?
        var used: UInt64
    }
    private struct Request {
        let id = UUID()
        let task: Task<RasterImage?, Error>
        let cached: Bool
    }
    package static let shared = ResourceIconImages()
    private let worker: WorkPool
    private let requestLimit: Int
    private var values: [Key: Entry] = [:]
    private var pending: [Key: Request] = [:]
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var clock: UInt64 = 0
    private var instanceWork = 0

    package init(worker: WorkPool = .inventory, requestLimit: Int = 32) {
        self.worker = worker
        self.requestLimit = max(1, requestLimit)
    }

    package func image(_ key: Key, cache: Bool = true, prepare: @escaping @Sendable () throws -> RasterImage?) async throws -> CGImage? {
        try Task.checkCancellation()
        clock &+= 1
        if cache, let cached = values[key] {
            values[key]?.used = clock
            return cached.image
        }
        while pending[key] == nil && (pending.count >= requestLimit || !cache && instanceWork >= 4) {
            try await waitForSlot()
            if cache, let cached = values[key] { return cached.image }
        }
        try Task.checkCancellation()
        let request: Request
        if let existing = pending[key] {
            request = existing
        } else {
            let worker = worker
            request = Request(task: Task { try await worker.run(prepare) }, cached: cache)
            pending[key] = request
            if !cache { instanceWork += 1 }
        }
        do {
            let raster = try await request.task.value
            if request.cached, let cached = values[key] {
                try Task.checkCancellation()
                return cached.image
            }
            let image: CGImage?
            if let raster {
                guard let ready = PixelImage.rgba(Data(raster.pixels), width: raster.width, height: raster.height) else {
                    throw WorldError.invalid("The resource icon has invalid pixels")
                }
                image = ready
            } else {
                image = nil
            }
            if pending[key]?.id == request.id {
                if request.cached {
                    clock &+= 1
                    values[key] = Entry(image: image, used: clock)
                    if values.count > 256, let oldest = values.min(by: { $0.value.used < $1.value.used })?.key { values.removeValue(forKey: oldest) }
                }
                finish(key, request: request)
            }
            try Task.checkCancellation()
            return image
        } catch {
            finish(key, request: request)
            throw error
        }
    }

    private func finish(_ key: Key, request: Request) {
        guard pending[key]?.id == request.id else { return }
        pending[key] = nil
        if !request.cached { instanceWork -= 1 }
        let ready = waiters.values
        waiters = [:]
        for waiter in ready { waiter.resume() }
    }

    private func waitForSlot() async throws {
        try Task.checkCancellation()
        guard waiters.count < 256 else { throw WorldError.invalid("The resource icon queue is full; try again") }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in waiters[id] = continuation }
        } onCancel: {
            Task { @MainActor [weak self] in self?.waiters.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
        try Task.checkCancellation()
    }
}
