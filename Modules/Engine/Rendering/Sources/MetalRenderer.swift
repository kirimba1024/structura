import Assets
import Concurrency
import Darwin
import Diagnostics
import Foundation
import Meshing
import Metal
import QuartzCore
import RenderStyle
import Synchronization
import Voxel
import WorldModel
import simd

package struct IsolatedTerrain: @unchecked Sendable {
    fileprivate let geometry: [ColumnAddress: MetalRenderer.Geometry]
    package let byteCount: Int
}

package enum FrameRenderResult: Equatable, Sendable {
    case completed, deferred
}

package struct DrawableFrame: @unchecked Sendable {
    package enum PreviewKind: Equatable, Sendable { case edit, brush, hover }

    package struct Retry: Sendable {
        let owner: ObjectIdentifier
        let ready: @Sendable () -> Void

        package init(owner: ObjectIdentifier, ready: @escaping @Sendable () -> Void) {
            self.owner = owner
            self.ready = ready
        }
    }

    package let texture: any MTLTexture
    package var drawable: (any CAMetalDrawable)? = nil
    package let camera: CameraSnapshot
    package var selection: SelectionOverlay? = nil
    package var preview: RenderPreview? = nil
    package var requestedDocumentRevision: UInt64?
    package var previewGeneration: UInt64?
    package var previewHasPreparedEdit = false
    package var previewAcceptedRevision: UInt64?
    package var previewKind: PreviewKind = .edit
    package var previewRotation: PreviewRotation? = nil
    package var previewTranslation = SIMD3<Double>.zero
    package var bounds: BlockSelection? = nil
    package var isolation: BlockSelection?
    package var isolatedTerrain: IsolatedTerrain?
    package var isolatedTerrainRevision: UInt64?
    package var isolatesSceneObjects = false
    package var visibleEntityKeys: Set<Data>?
    package var hover: OutlineBox? = nil
    package var brush: BrushCursor? = nil
    package var strokeOutline: BrushStrokeOutline? = nil
    package var trimmedBounds: [BlockSelection] = []
    package var volumeOverlay: VolumeOverlay? = nil
    package var auras: [EntityAura] = []
    package var pending: BlockSelection? = nil
    package var stampBounds: [BlockSelection] = []
    package var entityStroke: EntityStrokePreview?
    package var showsPendingEdits = true
    package var guides: GuideLines? = nil
    package var view = ViewOptions()
    package var clip: SIMD4<Float> = .zero
    package var clip2: SIMD4<Float> = .zero
    package var fog: SIMD4<Float> = .zero
    package var worldEnvironment: WorldEnvironment?
    package var dimensionID = ""
    package var biome: String?
    package var time: Double?
    package var effectTime: Double?
    package var visibleArea: SIMD4<Int>?
    package var pixelScale: Float = 1
    package var requestedAt: Double?
    package var callbackAt: Double?
    package var requestInterval: Double?
    package var displayDeadline: Double?
    package var targetPresentationAt: Double?
    package var viewportStages = SIMD4<Double>(repeating: 0)
    package var missedRequests = 0
    package var referenceTerrain = false
    package var presentationState = "Offscreen"
    package var presentationActivity: String?
    package var targetFPS: Float?
    package var presentationID: UUID?
    package var presentationIsPrimary = true
    package var encoded: (@Sendable () -> Void)?
    package var retry: Retry?
    fileprivate var hasSceneGuides: Bool {
        guides != nil || selection?.showsBounds == true || bounds != nil || pending != nil || hover != nil || entityStroke != nil || strokeOutline != nil
            || brush != nil || !stampBounds.isEmpty || !trimmedBounds.isEmpty
    }

    package init(
        texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, camera: CameraSnapshot, selection: SelectionOverlay? = nil,
        preview: RenderPreview? = nil, bounds: BlockSelection? = nil, hover: OutlineBox? = nil, brush: BrushCursor? = nil, auras: [EntityAura] = [],
        pending: BlockSelection? = nil, guides: GuideLines? = nil, view: ViewOptions = ViewOptions(), clip: SIMD4<Float> = .zero, clip2: SIMD4<Float> = .zero,
        fog: SIMD4<Float> = .zero
    ) {
        self.texture = texture
        self.drawable = drawable
        self.camera = camera
        self.selection = selection
        self.preview = preview
        self.bounds = bounds
        self.hover = hover
        self.brush = brush
        self.auras = auras
        self.pending = pending
        self.guides = guides
        self.view = view
        self.clip = clip
        self.clip2 = clip2
        self.fog = fog
    }
}

package struct ModelFrame: @unchecked Sendable {
    package let texture: any MTLTexture
    package var drawable: (any CAMetalDrawable)? = nil
    package let eye: SIMD3<Float>
    package let center: SIMD3<Float>
    package let aspect: Float
    package var animatedTextures = true
    package var time: Double? = nil
    package var requestedAt: Double?
    package var presentationState = "Offscreen"
    package var presentationActivity: String?
    package var targetFPS: Float?
    package var presentationID: UUID?
    package var presentationIsPrimary = true
    package var transparentBackground = false
    package init(
        texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, eye: SIMD3<Float>, center: SIMD3<Float>, aspect: Float,
        animatedTextures: Bool = true, time: Double? = nil, transparentBackground: Bool = false
    ) {
        self.texture = texture
        self.drawable = drawable
        self.eye = eye
        self.center = center
        self.aspect = aspect
        self.animatedTextures = animatedTextures
        self.time = time
        self.transparentBackground = transparentBackground
    }
}

package typealias CameraFrame = RenderCameraFrame

extension RenderCameraFrame {
    package init(
        right: SIMD4<Float>, up: SIMD4<Float>, forward: SIMD4<Float>, projection: SIMD4<Float>, clip: SIMD4<Float> = .zero,
        clip2: SIMD4<Float> = .zero, fog: SIMD4<Float> = .zero, flags: UInt32 = 0, daylightLevel: UInt32 = 255,
        animationPhase: UInt32 = 0, gridOffset: SIMD2<Float> = .zero
    ) {
        self.init()
        self.right = right
        self.up = up
        self.forward = forward
        self.projection = projection
        self.clip = clip
        self.clip2 = clip2
        self.fog = fog
        self.flags = flags
        self.daylightLevel = daylightLevel
        self.animationPhase = animationPhase
        self.gridOffset = gridOffset
        previewRotation = SIMD4(0, 0, 1, 0)
    }
}

package actor MetalRenderer: TerrainDestination {
    private enum GeometryPass: Int {
        case terrain = 0
        case overlays = 1
        case objects = 2
    }
    private enum BlendSource: Int {
        case terrain = 0
        case objects = 1
        case sceneObjects = 2
        case preview = 3
    }
    private static let quadsPerDraw = 16_384
    private static let quadIndexData: Data = {
        let corners: [UInt16] = [0, 1, 2, 0, 2, 3]
        var indices = [UInt16](repeating: 0, count: quadsPerDraw * 6)
        for quad in 0..<quadsPerDraw {
            let base = UInt16(quad * 4)
            for index in 0..<6 { indices[quad * 6 + index] = base + corners[index] }
        }
        return indices.withUnsafeBytes { Data($0) }
    }()
    private let quadIndices: any MTLBuffer
    private var sceneObjects: (buffer: any MTLBuffer, count: Int, origin: BlockPosition, order: BlendOrder?, opaque: [Range<Int>], bytes: Int)?
    fileprivate struct Geometry: @unchecked Sendable {
        let identity: UUID?
        let opaque: (buffer: any MTLBuffer, count: Int)?
        let translucent: (buffer: any MTLBuffer, count: Int)?
        let overlays: (buffer: any MTLBuffer, count: Int)?
        let objects: (buffer: any MTLBuffer, count: Int)?
        let terrainOrder: BlendOrder?
        let objectOrder: BlendOrder?
        let opaqueObjectRanges: [Range<Int>]
        let billboards: EntityBillboardBuffers?
        let entityRanges: [EntityMeshRange]
        var previewObjectRanges: [Range<Int>]?
        let margin: Float
        let missingSavedLight: Bool
        let bytes: Int
        let minimumY: Int
        let maximumY: Int
        let weather: (buffer: any MTLBuffer, count: Int)?
        let effects: [EntityEffect]
    }
    package nonisolated let device: any MTLDevice
    package nonisolated let materialResources: RenderMaterials
    private let queue: any MTLCommandQueue
    private let opaquePipeline: any MTLRenderPipelineState
    private let waterPipeline: any MTLRenderPipelineState
    private let compactOpaquePipeline: any MTLRenderPipelineState
    private let compactWaterPipeline: any MTLRenderPipelineState
    private let gridOpaquePipeline: any MTLRenderPipelineState
    private let gridWaterPipeline: any MTLRenderPipelineState
    private let compactObjectPipeline: any MTLRenderPipelineState
    private let objectBlendPipeline: any MTLRenderPipelineState
    private let compactObjectBlendPipeline: any MTLRenderPipelineState
    private let selectionPipeline: any MTLRenderPipelineState
    private let outlinePipeline: any MTLRenderPipelineState
    private let brushOutlinePipeline: any MTLRenderPipelineState
    private let entityStrokePipeline: any MTLRenderPipelineState
    private let volumes: RenderVolumes
    private let previewPipeline: any MTLRenderPipelineState
    private let previewBlendPipeline: any MTLRenderPipelineState
    private let entityOutlines: EntityOutlines
    private let guidePipeline: any MTLRenderPipelineState
    private let buildGridPipeline: any MTLRenderPipelineState
    private let modelPipeline: any MTLRenderPipelineState
    private let modelBlendPipeline: any MTLRenderPipelineState
    private let blendDepthRead: any MTLDepthStencilState
    package private(set) var lastTransparencySortCPU = Double(0)
    private let guideBuffers: [any MTLBuffer]
    private let brushWork = WorkPool(name: "Brush outline", count: 1, priority: .interactive)
    private var preparingResources = 0
    private var resourceWaiters: [CheckedContinuation<Void, Never>] = []
    private nonisolated let allocateGeometryBuffer: @Sendable (UnsafeRawBufferPointer) -> (any MTLBuffer)?
    private var brushGeometry: (settings: BrushSettings, buffer: any MTLBuffer, count: Int)?
    private var requestedBrush: BrushSettings?
    private var terrainHoverGeometry = TerrainHoverGeometry()
    package var terrainHoverUploads: Int { terrainHoverGeometry.uploads }
    package var terrainHoverBytes: Int { terrainHoverGeometry.byteCount }
    private var strokeGeometry: (id: UUID, buffer: any MTLBuffer, count: Int)?
    private var entityStrokeGeometry: (id: UUID, buffer: any MTLBuffer, count: Int)?
    package private(set) var entityStrokeUploads = 0
    package var entityStrokeBytes: Int { entityStrokeGeometry?.buffer.length ?? 0 }
    package var volumeOverlayUploads: Int { volumes.uploads }
    package var volumeOverlayBytes: Int { volumes.bytes }
    package private(set) var strokeOutlineUploads = 0
    package var strokeOutlineBytes: Int { strokeGeometry?.buffer.length ?? 0 }
    private var maskedEntities = Set<Data>()
    private var committedPreview: (preview: RenderPreview, revision: UInt64, addresses: Set<ColumnAddress>)?
    private var installedIsolationRevision: UInt64?
    private var previewHandoffs: PreviewHandoffs
    private nonisolated let editorScene = EditorSceneResources()
    private let modelOwner = UUID()
    private let allocateModelBuffer: @Sendable ([PreviewVertex]) -> (any MTLBuffer)?
    private var modelDepth: [SIMD2<Int>: any MTLTexture] = [:]
    private var modelDepthOrder: [SIMD2<Int>] = []
    package private(set) var modelDepthAllocations = 0
    private var modelInFlight = 0
    private var freeModelSlots = Array(0..<RenderingResources.modelFrameSlots)
    private let modelAnimationBuffers: [any MTLBuffer]
    private let objectPipeline: any MTLRenderPipelineState
    private let objectTexture: any MTLTexture
    private let blendMipTexture: any MTLTexture
    private let portalSky: any MTLTexture
    private let portalSurface: any MTLTexture
    private let depthWrite: any MTLDepthStencilState
    private let depthRead: any MTLDepthStencilState
    private let atmosphere: AtmosphereRenderer
    private let effects: EffectRenderer
    private let uniforms: [any MTLBuffer]
    private let animationBuffers: [any MTLBuffer]
    private let animations: [TextureAnimation]
    private let animationBase: [SIMD4<UInt32>]
    private let portalLayers: [Int]
    private let animationStart: Double
    private let modelMargin: Float
    private let models: any MTLBuffer
    private let texture: any MTLTexture
    private var depth: (any MTLTexture)?
    private var geometry: [ColumnAddress: Geometry] = [:]
    private var drawOrder = TerrainDrawOrder()
    private var demandRevision: UInt64 = 0
    private var requiredRevision: [ColumnAddress: UInt64] = [:]
    private var installedRevision: [ColumnAddress: UInt64] = [:]
    private var retained = Set<ColumnAddress>()
    private var freeSlots = Array(0..<Int(RenderFrameSlots))
    private var sceneSlotWaiters: [CheckedContinuation<Void, Never>] = []
    private var sceneRedraws: [ObjectIdentifier: @Sendable () -> Void] = [:]
    private var stopped = false
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []
    private var runtime = RuntimeMetrics()
    private var primarySceneIsModel = false
    private var metrics: FrameMetrics
    private let diagnostics = WorkPool(name: "Frame diagnostics", count: 1, priority: .maintenance)
    private var viewportPixels = [Int]()
    private var captureURL: URL?
    private var captureInFlight = false
    private var captureError: String?
    private let captureWriter = WorkPool(name: "Frame capture", count: 1, priority: .maintenance)
    package private(set) var bytes = 0
    private let byteLimit: Int

    package init(
        device: any MTLDevice, materials: MaterialLibrary, openedAt: Double, byteLimit: Int = 768 << 20, diagnostics: DiagnosticMode = .normal,
        materialStore: RenderMaterialStore? = nil, showsAcceptedChangeBounds: Bool = true, usesIsolatedTerrain: Bool = false,
        commandQueue: (any MTLCommandQueue)? = nil,
        modelAllocator: (@Sendable ([PreviewVertex]) -> (any MTLBuffer)?)? = nil,
        geometryAllocator: (@Sendable (UnsafeRawBufferPointer) -> (any MTLBuffer)?)? = nil
    ) throws {
        self.device = device
        self.byteLimit = byteLimit
        installedIsolationRevision = usesIsolatedTerrain ? 0 : nil
        previewHandoffs = PreviewHandoffs(showsChangeBounds: showsAcceptedChangeBounds)
        allocateModelBuffer =
            modelAllocator ?? { vertices in
                vertices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            }
        allocateGeometryBuffer = geometryAllocator ?? { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        guard let queue = commandQueue ?? device.makeCommandQueue(), queue.device === device else {
            throw WorldError.invalid("Metal command queue is unavailable for this device")
        }
        guard let library = try? device.makeDefaultLibrary(bundle: RenderingResources.bundle) else {
            throw WorldError.invalid("Metal library is unavailable")
        }
        self.queue = queue
        guard let indices = Self.quadIndexData.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        else {
            throw WorldError.invalid("Metal quad index allocation failed")
        }
        quadIndices = indices
        atmosphere = try AtmosphereRenderer(device: device, library: library, resources: materials.atmosphere)
        effects = try EffectRenderer(device: device, library: library)
        func pipeline(blend: Bool, objects: Bool = false, compact: Bool = false, grid: Bool = false, ordered: Bool = false) throws -> any MTLRenderPipelineState
        {
            let descriptor = MTLRenderPipelineDescriptor()
            let constants = MTLFunctionConstantValues()
            var features = !compact
            for index in 0..<2 { constants.setConstantValue(&features, type: .bool, index: index) }
            var gridEnabled = features || grid
            constants.setConstantValue(&gridEnabled, type: .bool, index: 2)
            var ordered = ordered
            constants.setConstantValue(&ordered, type: .bool, index: 3)
            descriptor.vertexFunction = try library.makeFunction(name: objects ? "objectVertex" : "terrainVertex", constantValues: constants)
            descriptor.fragmentFunction = try library.makeFunction(name: objects ? "objectFragment" : "terrainFragment", constantValues: constants)
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            descriptor.depthAttachmentPixelFormat = .depth32Float
            if blend {
                descriptor.colorAttachments[0].isBlendingEnabled = true
                descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        opaquePipeline = try pipeline(blend: false)
        waterPipeline = try pipeline(blend: true, ordered: true)
        objectPipeline = try pipeline(blend: true, objects: true)
        compactOpaquePipeline = try pipeline(blend: false, compact: true)
        compactWaterPipeline = try pipeline(blend: true, compact: true, ordered: true)
        gridOpaquePipeline = try pipeline(blend: false, compact: true, grid: true)
        gridWaterPipeline = try pipeline(blend: true, compact: true, grid: true, ordered: true)
        compactObjectPipeline = try pipeline(blend: true, objects: true, compact: true)
        objectBlendPipeline = try pipeline(blend: true, objects: true, ordered: true)
        compactObjectBlendPipeline = try pipeline(blend: true, objects: true, compact: true, ordered: true)
        let selectionDescriptor = MTLRenderPipelineDescriptor()
        selectionDescriptor.vertexFunction = library.makeFunction(name: "selectionVertex")
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "selectionFragment")
        selectionDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        selectionDescriptor.colorAttachments[0].isBlendingEnabled = true
        selectionDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        selectionDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        selectionDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        selectionDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        selectionPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.vertexFunction = library.makeFunction(name: "outlineVertex")
        outlinePipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.vertexFunction = library.makeFunction(name: "brushOutlineVertex")
        brushOutlinePipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.vertexFunction = library.makeFunction(name: "entityStrokeVertex")
        entityStrokePipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        volumes = try RenderVolumes(device: device, library: library)
        selectionDescriptor.vertexFunction = library.makeFunction(name: "guideVertex")
        guidePipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.depthAttachmentPixelFormat = .depth32Float
        selectionDescriptor.vertexFunction = library.makeFunction(name: "buildGridVertex")
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "buildGridFragment")
        buildGridPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        entityOutlines = try EntityOutlines(device: device, library: library)
        let plainConstants = MTLFunctionConstantValues()
        var disabledOrder = false
        plainConstants.setConstantValue(&disabledOrder, type: .bool, index: 3)
        let plainPreview = try library.makeFunction(name: "previewVertex", constantValues: plainConstants)
        selectionDescriptor.vertexFunction = try library.makeFunction(name: "worldPreviewVertex", constantValues: plainConstants)
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "previewFragment")
        previewPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        let orderConstants = MTLFunctionConstantValues()
        var enabledOrder = true
        orderConstants.setConstantValue(&enabledOrder, type: .bool, index: 3)
        selectionDescriptor.vertexFunction = try library.makeFunction(name: "worldPreviewVertex", constantValues: orderConstants)
        previewBlendPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.vertexFunction = try library.makeFunction(name: "previewVertex", constantValues: orderConstants)
        let modelConstants = MTLFunctionConstantValues()
        var writesMask = false
        modelConstants.setConstantValue(&writesMask, type: .bool, index: 4)
        selectionDescriptor.fragmentFunction = try library.makeFunction(name: "modelFragment", constantValues: modelConstants)
        modelBlendPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.vertexFunction = plainPreview
        selectionDescriptor.colorAttachments[0].isBlendingEnabled = false
        modelPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        guideBuffers = try (0..<Int(RenderFrameSlots)).map { _ in
            guard let buffer = device.makeBuffer(length: 64 << 10, options: .storageModeShared) else {
                throw WorldError.invalid("Metal guide allocation failed")
            }
            return buffer
        }
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .greaterEqual
        descriptor.isDepthWriteEnabled = true
        guard let depthWrite = device.makeDepthStencilState(descriptor: descriptor) else { throw WorldError.invalid("Metal depth allocation failed") }
        self.depthWrite = depthWrite
        let blendDescriptor = MTLDepthStencilDescriptor()
        blendDescriptor.depthCompareFunction = .greater
        blendDescriptor.isDepthWriteEnabled = false
        guard let blendDepthRead = device.makeDepthStencilState(descriptor: blendDescriptor) else {
            throw WorldError.invalid("Metal blend depth allocation failed")
        }
        self.blendDepthRead = blendDepthRead
        descriptor.isDepthWriteEnabled = false
        guard let depthRead = device.makeDepthStencilState(descriptor: descriptor) else { throw WorldError.invalid("Metal depth allocation failed") }
        self.depthRead = depthRead
        uniforms = try (0..<Int(RenderFrameSlots)).map { _ in
            guard let buffer = device.makeBuffer(length: MemoryLayout<CameraFrame>.stride, options: .storageModeShared) else {
                throw WorldError.invalid("Metal uniform allocation failed")
            }
            return buffer
        }
        let resources = try materialStore?.resources(device: device, materials: materials) ?? RenderMaterials(device: device, materials: materials)
        animations = materials.animations
        animationStart = openedAt
        animationBase = materials.textures.enumerated().map { index, texture in
            let kind: UInt32 =
                texture.name == PortalResources.textureName
                ? RenderPortalTexture
                : texture.name == PortalResources.gatewayTextureName ? RenderGatewayTexture : ["lava_still", "lava_flow"].contains(texture.name) ? 1 : 0
            return SIMD4(UInt32(index), UInt32(index), 0, kind | resources.blendMipmapLayers[index] << RenderBlendMipmapShift)
        }
        let base = animationBase
        portalLayers = base.indices.filter { base[$0].w == RenderPortalTexture || base[$0].w == RenderGatewayTexture }
        guard animations.allSatisfy({ base.indices.contains($0.base) }) else { throw WorldError.invalid("Invalid texture animation references") }
        func animationBuffer() throws -> any MTLBuffer {
            guard let buffer = device.makeBuffer(length: max(1, base.count) * MemoryLayout<SIMD4<UInt32>>.stride, options: .storageModeShared) else {
                throw WorldError.invalid("Metal animation allocation failed")
            }
            if !base.isEmpty { base.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
            return buffer
        }
        animationBuffers = try (0..<Int(RenderFrameSlots)).map { _ in
            try animationBuffer()
        }
        modelAnimationBuffers = try (0..<RenderingResources.modelFrameSlots).map { _ in
            try animationBuffer()
        }
        materialResources = resources
        texture = resources.texture
        blendMipTexture = resources.blendMipTexture
        objectTexture = resources.objectTexture
        portalSky = resources.portalSky
        portalSurface = resources.portalSurface
        models = resources.models
        modelMargin = resources.modelMargin
        metrics = FrameMetrics(openedAt: openedAt, mode: diagnostics)
    }

    package func invalidate(_ addresses: Set<ColumnAddress>, documentRevision: UInt64) {
        for address in addresses { requiredRevision[address] = max(requiredRevision[address, default: 0], documentRevision) }
    }

    package func install(_ packets: [TerrainPacket], removing: Set<ColumnAddress>, documentRevision: UInt64) async throws -> UInt64? {
        guard !stopped else { return nil }
        await beginResourcePreparation()
        defer { endResourcePreparation() }
        guard !stopped else { return nil }
        try Task.checkCancellation()
        let visible = packets.filter { retained.contains($0.address) }
        let removed = removing.intersection(retained)
        let addresses = Set(visible.map(\.address))
        guard addresses.isDisjoint(with: removed) else { throw WorldError.invalid("Terrain replacement also removes the same column") }
        let changed = addresses.union(removed)
        guard
            changed.allSatisfy({ documentRevision >= requiredRevision[$0, default: 0] && documentRevision >= installedRevision[$0, default: 0] })
        else { return nil }
        var unchanged: [ColumnAddress: UUID] = [:]
        let uploads = visible.filter { packet in
            guard let identity = packet.renderIdentity, geometry[packet.address]?.identity == identity else { return true }
            unchanged[packet.address] = identity
            return false
        }
        let added = uploads.reduce(0) { $0 + geometryBytes($1) }
        let replaced = changed.reduce(0) { $0 + (unchanged[$1] == nil ? geometry[$1]?.bytes ?? 0 : 0) }
        guard bytes - replaced + added + (sceneObjects?.bytes ?? 0) <= byteLimit else {
            throw WorldError.invalid("Terrain replacement exceeds the rendering memory budget")
        }
        guard !changed.isEmpty else { return demandRevision }
        var replacements: [ColumnAddress: Geometry] = [:]
        if !uploads.isEmpty {
            replacements = try await prepareResources { [self] check in
                var result: [ColumnAddress: Geometry] = [:]
                for packet in uploads {
                    try check()
                    result[packet.address] = try upload(packet, check: check)
                }
                return result
            }
        }
        guard !stopped else { return nil }
        try Task.checkCancellation()
        replacements = replacements.filter { retained.contains($0.key) }
        let removals = removed.intersection(retained)
        unchanged = unchanged.filter { retained.contains($0.key) }
        guard unchanged.allSatisfy({ geometry[$0.key]?.identity == $0.value }) else { return nil }
        let installed = Set(replacements.keys).union(removals).union(unchanged.keys)
        guard installed.allSatisfy({ documentRevision >= requiredRevision[$0, default: 0] && documentRevision >= installedRevision[$0, default: 0] })
        else { return nil }
        let replacementBytes = replacements.reduce(0) { $0 + $1.value.bytes - (geometry[$1.key]?.bytes ?? 0) }
        let removedBytes = removals.reduce(0) { $0 + (geometry[$1]?.bytes ?? 0) }
        guard bytes + replacementBytes - removedBytes + (sceneObjects?.bytes ?? 0) <= byteLimit else {
            throw WorldError.invalid("Terrain replacement exceeds the rendering memory budget")
        }
        for (address, var replacement) in replacements {
            replacement.previewObjectRanges = EntityMeshRange.visible(
                replacement.entityRanges, count: replacement.objects?.count ?? 0, excluding: maskedEntities)
            let previous = geometry.updateValue(replacement, forKey: address)
            bytes += replacement.bytes - (previous?.bytes ?? 0)
            if previous == nil { drawOrder.invalidate() }
            installedRevision[address] = documentRevision
        }
        for address in removals {
            if let previous = geometry.removeValue(forKey: address) {
                bytes -= previous.bytes
                drawOrder.invalidate()
            }
            installedRevision[address] = documentRevision
        }
        for address in unchanged.keys { installedRevision[address] = documentRevision }
        retireCommittedPreview()
        return demandRevision
    }

    package func prepareIsolation(_ packets: [TerrainPacket]) async throws -> IsolatedTerrain {
        guard !stopped else { throw CancellationError() }
        await beginResourcePreparation()
        defer { endResourcePreparation() }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        let size = packets.reduce(0) { $0 + geometryBytes($1) }
        guard size <= min(128 << 20, max(0, byteLimit - bytes - (sceneObjects?.bytes ?? 0))) else {
            throw WorldError.invalid("Isolate exceeds the available rendering memory; select a smaller volume")
        }
        let ready = try await prepareResources { [self] check in
            var result: [ColumnAddress: Geometry] = [:]
            for packet in packets {
                try check()
                result[packet.address] = try upload(packet, check: check)
            }
            return result
        }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        let actualSize = ready.values.reduce(0) { $0 + $1.bytes }
        guard actualSize <= min(128 << 20, max(0, byteLimit - bytes - (sceneObjects?.bytes ?? 0))) else {
            throw WorldError.invalid("Isolate exceeds the available rendering memory; select a smaller volume")
        }
        return IsolatedTerrain(geometry: ready, byteCount: actualSize)
    }

    private func beginResourcePreparation() async {
        preparingResources += 1
        if preparingResources > 1 { await withCheckedContinuation { resourceWaiters.append($0) } }
    }

    private func endResourcePreparation() {
        preparingResources -= 1
        if !resourceWaiters.isEmpty { resourceWaiters.removeFirst().resume() }
        resumeFinishWaiters()
    }

    private func prepareResources<Value: Sendable>(_ work: @escaping @Sendable (@Sendable () throws -> Void) throws -> Value) async throws -> Value {
        let cancelled = Mutex(false)
        let preparation = Task {
            try await WorkPool.graphics.runCancellable { check in
                try work {
                    try check()
                    if cancelled.withLock({ $0 }) { throw CancellationError() }
                }
            }
        }
        return try await withTaskCancellationHandler {
            try await preparation.value
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private nonisolated func geometryBuffer<Value>(_ values: [Value]) throws -> (buffer: any MTLBuffer, count: Int)? {
        guard !values.isEmpty else { return nil }
        guard let buffer = values.withUnsafeBytes(allocateGeometryBuffer) else { throw WorldError.invalid("Metal geometry allocation failed") }
        return (buffer, values.count)
    }

    private nonisolated func geometryBytes(_ packet: TerrainPacket) -> Int {
        var blended = 0
        var ranges = 0
        var inRange = false
        for quad in packet.objects {
            if quad.surface.alpha == .blend {
                blended += 1
                inRange = false
            } else if !inRange {
                ranges += 1
                inRange = true
            }
        }
        let terrain = BlendOrder.bytes(count: packet.translucent.count, slots: RenderingResources.frameSlots, device: device)
        let objects = BlendOrder.bytes(count: blended, slots: RenderingResources.frameSlots, device: device, partitioned: true)
        let opaque = blended > 0 ? ranges * MemoryLayout<Range<Int>>.stride : 0
        return packet.byteCount + terrain + objects + opaque
            + EntityBillboardBuffers.gpuBytes(packet.billboards, slots: RenderingResources.frameSlots, device: device)
    }

    private nonisolated func objectBlend(
        _ quads: [ObjectQuad], buffer: any MTLBuffer, billboards: [EntityBillboard] = [], check: @Sendable () throws -> Void = {}
    ) throws -> (order: BlendOrder?, opaque: [Range<Int>]) {
        let count = quads.reduce(0) { $0 + ($1.surface.alpha == .blend ? 1 : 0) }
        guard count > 0 else { return (nil, []) }
        var centers: [SIMD4<Float>] = []
        var sources: [UInt32] = []
        var opaque: [Range<Int>] = []
        var first = 0
        centers.reserveCapacity(count)
        sources.reserveCapacity(count)
        for (index, quad) in quads.enumerated() where quad.surface.alpha == .blend {
            if index & 4095 == 0 { try check() }
            let g = quad.geometry
            let mean = (g.p0 + g.p1 + g.p2 + g.p3) / 4
            centers.append(SIMD4(mean.x, mean.y, mean.z, Float(bitPattern: UInt32(quad.surfaceLayer) | UInt32(quad.billboardIndex) << 8)))
            sources.append(UInt32(index))
            if first < index { opaque.append(first..<index) }
            first = index + 1
        }
        if first < quads.count { opaque.append(first..<quads.count) }
        let order = try BlendOrder.prepare(
            centers: centers, sources: sources, geometry: buffer, stride: MemoryLayout<ObjectQuad>.stride,
            slots: RenderingResources.frameSlots, device: device, billboards: billboards, partitioned: true, check: check)
        return (order, opaque)
    }

    private nonisolated func upload(_ packet: TerrainPacket, check: @Sendable () throws -> Void = {}) throws -> Geometry {
        guard packet.effects.count <= EntityEffect.columnLimit, packet.effects.allSatisfy(\.valid) else { throw WorldError.invalid("Invalid effect previews") }
        guard packet.billboards.count <= Int(RenderBillboardLimit), packet.billboards.allSatisfy(\.valid),
            packet.objects.allSatisfy({ Int($0.billboardIndex) <= packet.billboards.count })
        else { throw WorldError.invalid("Invalid entity billboard references") }
        let margin = packet.objects.reduce(modelMargin) { margin, quad in
            let bounds = EntityDisplay.bounds(quad, billboards: packet.billboards)
            return max(margin, -bounds.lower.x, -bounds.lower.z, bounds.upper.x - 16, bounds.upper.z - 16)
        }
        let translucent = try geometryBuffer(packet.translucent)
        let objects = try geometryBuffer(packet.objects)
        var terrainOrder: BlendOrder?
        if let translucent {
            let shapes = UnsafeBufferPointer(
                start: materialResources.models.contents().assumingMemoryBound(to: ModelQuad.self), count: materialResources.modelCount)
            let centers = try packet.translucent.enumerated().map { index, quad -> SIMD4<Float> in
                if index & 4095 == 0 { try check() }
                let face = try SurfaceMesh.unpack(quad, offset: .zero, models: shapes)
                let center = face.points.reduce(.zero, +) / 4
                return SIMD4(center, 0)
            }
            terrainOrder = try BlendOrder.prepare(
                centers: centers, sources: centers.indices.map { UInt32($0) }, geometry: translucent.buffer,
                stride: MemoryLayout<TerrainQuad>.stride, slots: RenderingResources.frameSlots, device: device, check: check)
        }
        let objectSort = try objects.map { try objectBlend(packet.objects, buffer: $0.buffer, billboards: packet.billboards, check: check) }
        let opaqueRanges = objectSort?.opaque ?? []
        let billboards = try EntityBillboardBuffers.prepare(packet.billboards, slots: RenderingResources.frameSlots, device: device)
        let size =
            packet.byteCount + (terrainOrder?.byteCount ?? 0) + (objectSort?.order?.byteCount ?? 0) + opaqueRanges.capacity * MemoryLayout<Range<Int>>.stride
            + (billboards?.gpuBytes ?? 0)
        return try Geometry(
            identity: packet.renderIdentity, opaque: geometryBuffer(packet.opaque), translucent: translucent, overlays: geometryBuffer(packet.overlays),
            objects: objects, terrainOrder: terrainOrder, objectOrder: objectSort?.order, opaqueObjectRanges: opaqueRanges,
            billboards: billboards, entityRanges: packet.entityRanges, previewObjectRanges: nil,
            margin: max(margin, packet.effects.isEmpty ? 0 : 16), missingSavedLight: packet.missingSavedLight, bytes: size, minimumY: packet.minimumY,
            maximumY: packet.maximumY, weather: geometryBuffer(packet.weather), effects: packet.effects)
    }

    package func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) -> Set<ColumnAddress> {
        guard revision >= demandRevision else { return Set(geometry.keys) }
        demandRevision = revision
        retained = addresses
        for address in Array(geometry.keys) where !addresses.contains(address) {
            bytes -= geometry.removeValue(forKey: address)!.bytes
            drawOrder.invalidate()
        }
        installedRevision = installedRevision.filter { addresses.contains($0.key) }
        retireCommittedPreview()
        return Set(geometry.keys.filter { installedRevision[$0, default: 0] >= requiredRevision[$0, default: 0] })
    }

    package func capture(to path: URL) {
        guard !stopped else { return }
        captureURL = path
    }

    package func finish() async {
        stopped = true
        sceneRedraws.removeAll()
        notifySceneSlotAvailable()
        if captureURL != nil {
            captureError = "Requested frame capture was not submitted"
            captureURL = nil
        }
        if freeSlots.count < uniforms.count || captureInFlight || modelInFlight > 0 || preparingResources > 0 {
            await withCheckedContinuation { finishWaiters.append($0) }
        }
        strokeGeometry = nil
        terrainHoverGeometry.clear()
        entityStrokeGeometry = nil
        volumes.reset()
        entityOutlines.reset()
        committedPreview = nil
        previewHandoffs = PreviewHandoffs()
        editorScene.reset()
        modelDepth.removeAll()
        modelDepthOrder.removeAll()
    }

    package func prepareModel(_ value: SelectionModel) async throws -> RenderModel {
        guard !stopped else { throw CancellationError() }
        try Task.checkCancellation()
        await beginResourcePreparation()
        defer { endResourcePreparation() }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        let owner = modelOwner
        let device = device
        let allocate = allocateModelBuffer
        let ready = try await prepareResources { check in try RenderModel.prepare(value, owner: owner, device: device, allocate: allocate, check: check) }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        return ready
    }

    private func updateAnimation(_ buffer: any MTLBuffer, at time: Double, enabled: Bool) {
        guard !animations.isEmpty || !portalLayers.isEmpty else { return }
        let frames = buffer.contents().bindMemory(to: SIMD4<UInt32>.self, capacity: animationBase.count)
        for animation in animations {
            var value = enabled ? animation.sample(at: time - animationStart) : animationBase[animation.base]
            value.w = animationBase[animation.base].w
            frames[animation.base] = value
        }
        for layer in portalLayers {
            var value = animationBase[layer]
            value.z = enabled && time.isFinite ? Float(max(0, time - animationStart).truncatingRemainder(dividingBy: 1200) / 1200).bitPattern : 0
            frames[layer] = value
        }
    }

    @discardableResult package func drawModel(
        _ frame: ModelFrame, model: RenderModel, onFailure: (@Sendable (String) -> Void)? = nil, completion: (@Sendable () -> Void)? = nil
    ) -> Bool {
        guard model.owner == modelOwner else {
            onFailure?("The prepared model belongs to another renderer")
            completion?()
            return false
        }
        guard !stopped, !freeModelSlots.isEmpty else {
            completion?()
            return false
        }
        if frame.presentationIsPrimary { primarySceneIsModel = true }
        let start = metrics.mode == .off ? nil : CACurrentMediaTime()
        let cpuStart = start.map { _ in clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
        guard let command = queue.makeCommandBuffer() else {
            onFailure?("Unable to allocate the model frame")
            completion?()
            return false
        }
        let width = frame.texture.width
        let height = frame.texture.height
        let size = SIMD2(width, height)
        if modelDepth[size] == nil {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = .renderTarget
            modelDepth[size] = device.makeTexture(descriptor: descriptor)
            if modelDepth[size] != nil { modelDepthAllocations += 1 }
        }
        guard let depth = modelDepth[size] else {
            onFailure?("Unable to allocate model depth")
            completion?()
            return false
        }
        modelDepthOrder.removeAll { $0 == size }
        modelDepthOrder.append(size)
        if modelDepthOrder.count > RenderingResources.modelFrameSlots { modelDepth.removeValue(forKey: modelDepthOrder.removeFirst()) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = frame.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let background = RenderingResources.editorSky
        pass.colorAttachments[0].clearColor =
            frame.transparentBackground ? MTLClearColorMake(0, 0, 0, 0) : MTLClearColorMake(background.x, background.y, background.z, 1)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 0
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            onFailure?("Unable to encode the model frame")
            completion?()
            return false
        }
        guard let slot = freeModelSlots.popLast() else {
            encoder.endEncoding()
            completion?()
            return false
        }
        let time = frame.time ?? CACurrentMediaTime()
        updateAnimation(modelAnimationBuffers[slot], at: time, enabled: frame.animatedTextures)
        encoder.setFragmentBuffer(modelAnimationBuffers[slot], offset: 0, index: 0)
        let forward = simd_normalize(frame.center - frame.eye)
        let sy = 1 / CameraSnapshot.tangent
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        model.billboards?.update(slot: slot, forward: forward)
        var camera = CameraFrame(
            right: SIMD4(right, 0), up: SIMD4(up, 0), forward: SIMD4(forward, 0), projection: SIMD4(sy / max(0.01, frame.aspect), sy, 0.05, 0))
        camera.viewport = SIMD4(Float(frame.texture.width), Float(frame.texture.height), 0, 0)
        var origin = SIMD4(-frame.eye, 0)
        encoder.setCullMode(.none)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setFragmentBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        bindEntityBillboards(model.billboards, slot: slot, encoder: encoder)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentTexture(objectTexture, index: 1)
        encoder.setFragmentTexture(portalSky, index: 5)
        encoder.setFragmentTexture(portalSurface, index: 6)
        encoder.setFragmentTexture(blendMipTexture, index: 7)
        var drawCalls = 0
        var vertices = 0
        lastTransparencySortCPU = 0
        for (part, blend, overlay) in [(model.opaque, false, false), (model.overlays, false, true), (model.translucent, true, false)] {
            guard let part else { continue }
            encoder.setRenderPipelineState(blend ? modelBlendPipeline : modelPipeline)
            encoder.setDepthStencilState(blend ? blendDepthRead : overlay ? depthRead : depthWrite)
            encoder.setDepthBias(overlay ? 4 : 0, slopeScale: 0, clamp: 0.000001)
            encoder.setVertexBuffer(part.buffer, offset: 0, index: 0)
            if blend {
                guard
                    let sorted = model.blendOrder?.ordered(
                        slot: slot, origin: SIMD3(origin.x, origin.y, origin.z), camera: camera,
                        transforms: model.billboards?.transforms(slot: slot),
                        columns: BlendColumnOrder(eye: SIMD3<Double>(frame.eye), forward: forward, parallel: false))
                else { continue }
                encoder.setVertexBuffer(sorted.buffer, offset: 0, index: 6)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: sorted.count * 6)
                lastTransparencySortCPU += sorted.cpuMilliseconds
                vertices += sorted.count * 6
            } else {
                if model.twoSidedOpaque && !overlay {
                    encoder.setCullMode(.front)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: part.count)
                    encoder.setCullMode(.back)
                    drawCalls += 1
                    vertices += part.count
                }
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: part.count)
                encoder.setCullMode(.none)
                vertices += part.count
            }
            drawCalls += 1
        }
        encoder.endEncoding()
        modelInFlight += 1
        var frameID: UInt64?
        if let start {
            let context = FrameContext(
                lighting: "Editor", savedLight: false, weather: "Clear", clouds: false, width: width, height: height, scene: "Model",
                presentation: frame.presentationState, activity: frame.presentationActivity, targetFPS: frame.targetFPS, primary: frame.presentationIsPrimary)
            var sample = RuntimeFrame(at: start, context: context)
            sample.presentationID = frame.presentationID
            sample.camera = SIMD3<Double>(frame.eye)
            sample.cameraForward = forward
            sample.drawCalls = drawCalls
            sample.quads = vertices / 6
            sample.transparencySortCPU = lastTransparencySortCPU
            if let requested = frame.requestedAt { sample[.queue] = (start - requested) * 1000 }
            sample[.objects] = (CACurrentMediaTime() - start) * 1000
            if let cpuStart { sample.encodingCPU = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1_000_000 }
            sample.timing = FrameTiming(requestedAt: frame.requestedAt, encodingStartedAt: start)
            frameID = runtime.record(sample)
            let recordedID = frameID
            let presentationID = frame.presentationID
            frame.drawable?.addPresentedHandler { [weak self] shown in
                let time = shown.presentedTime
                Task { await self?.modelPresented(at: time, context: context, presentationID: presentationID, frameID: recordedID) }
            }
        }
        let recordedID = frameID
        command.addCompletedHandler { [weak self] completed in
            let callbackAt = recordedID == nil ? 0 : CACurrentMediaTime()
            let gpuStart = completed.gpuStartTime
            let gpuEnd = completed.gpuEndTime
            let error = completed.error?.localizedDescription
            if let error { onFailure?("Unable to display the model: " + error) }
            Task {
                await self?.modelCompleted(slot: slot, gpuStart: gpuStart, gpuEnd: gpuEnd, callbackAt: callbackAt, error: error, frameID: recordedID)
                completion?()
            }
        }
        if let drawable = frame.drawable { command.present(drawable) }
        let commitStart = frameID.map { _ in CACurrentMediaTime() }
        command.commit()
        if let frameID, let commitStart { runtime.committed(frameID: frameID, startedAt: commitStart, finishedAt: CACurrentMediaTime()) }
        return true
    }

    private func modelPresented(at time: Double, context: FrameContext, presentationID: UUID?, frameID: UInt64?) {
        runtime.presented(at: time, context: context, presentationID: presentationID, frameID: frameID)
    }

    private func modelCompleted(slot: Int, gpuStart: Double, gpuEnd: Double, callbackAt: Double, error: String?, frameID: UInt64?) {
        freeModelSlots.append(slot)
        modelInFlight -= 1
        if let frameID {
            runtime.completed(frameID: frameID, gpuStartedAt: gpuStart, gpuFinishedAt: gpuEnd, callbackAt: callbackAt, recordedAt: CACurrentMediaTime())
        }
        if let error { captureError = error }
        resumeFinishWaiters()
    }

    private func resumeFinishWaiters() {
        guard stopped, freeSlots.count == uniforms.count, !captureInFlight, modelInFlight == 0, preparingResources == 0 else { return }
        let waiters = finishWaiters
        finishWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    package func prepareEditorPreview(_ geometry: PreviewGeometry?) async throws -> PreparedPreview? {
        guard let render = try await preparePreview(geometry) else { return nil }
        return editorScene.store(render)
    }

    package func prepareEditorIsolation(_ packets: [TerrainPacket]) async throws -> PreparedIsolation? {
        let render = try await prepareIsolation(packets)
        guard !stopped else { throw CancellationError() }
        return editorScene.store(render)
    }

    package nonisolated func resolvePreview(_ ready: PreparedPreview?) -> RenderPreview? {
        editorScene.preview(ready)
    }

    package nonisolated func resolveIsolation(_ ready: PreparedIsolation?) -> IsolatedTerrain? {
        editorScene.isolation(ready)
    }

    package func commitPreview(_ ready: PreparedPreview, revision: UInt64, addresses: Set<ColumnAddress>, erasing: Bool = false) {
        guard let render = resolvePreview(ready) else { return }
        commitPreview(render, revision: revision, addresses: addresses, erasing: erasing)
    }

    package func preparePreview(_ geometry: PreviewGeometry?) async throws -> RenderPreview? {
        guard !stopped, let geometry,
            !geometry.vertices.isEmpty || !geometry.effects.isEmpty || !geometry.replacedBlocks.isEmpty || !geometry.replacedEntities.isEmpty
                || geometry.sourceMask?.blocks.isEmpty == false
        else { return nil }
        guard geometry.vertices.count <= PreviewGeometry.vertexLimit else {
            throw WorldError.invalid("Detailed preview supports up to \(PreviewGeometry.faceLimit.formatted()) faces")
        }
        await beginResourcePreparation()
        defer { endResourcePreparation() }
        try Task.checkCancellation()
        guard !stopped else { return nil }
        let ready = try await prepareResources { [self] check in
            try check()
            return try uploadPreview(geometry, check: check)
        }
        try Task.checkCancellation()
        return stopped ? nil : ready
    }

    private nonisolated func uploadPreview(_ geometry: PreviewGeometry, check: @Sendable () throws -> Void = {}) throws -> RenderPreview {
        try geometry.validateFaceOrigins()
        guard geometry.billboards.count <= Int(RenderBillboardLimit), geometry.billboards.allSatisfy(\.valid) else {
            throw WorldError.invalid("Invalid display preview transforms")
        }
        let mask = try PreviewCellMask(geometry.replacedBlocks, origin: geometry.origin, source: geometry.sourceMask, check: check)
        let faceSize = Int(RenderPreviewVertexCount)
        guard geometry.vertices.count % faceSize == 0 else { throw WorldError.invalid("Invalid preview faces") }
        var vertices: [PreviewVertex] = []
        var blended: [PreviewVertex] = []
        var overlays: [PreviewVertex] = []
        let hasOrigins = geometry.faceOrigins.contains { $0 != .zero }
        var opaqueOrigins: [SIMD4<Int32>] = []
        var blendOrigins: [SIMD4<Int32>] = []
        var overlayOrigins: [SIMD4<Int32>] = []
        for start in stride(from: 0, to: geometry.vertices.count, by: faceSize) {
            if start & 4095 == 0 { try check() }
            let vertex = geometry.vertices[start]
            guard let flags = UInt32(exactly: vertex.position.w), let reference = UInt32(exactly: vertex.texture.w),
                flags <= RenderPreviewIntegerLimit, reference <= RenderPreviewIntegerLimit,
                Int(RenderPreviewBillboard(reference)) <= geometry.billboards.count,
                RenderPreviewInterpolatesLight(flags) == 0 || RenderPreviewHasLight(flags) != 0
            else { throw WorldError.invalid("Invalid preview material") }
            let face = geometry.vertices[start..<start + faceSize]
            let faceOrigin = hasOrigins ? geometry.faceOrigins[start / faceSize] : .zero
            for vertex in face.dropFirst() {
                guard UInt32(exactly: vertex.position.w) == flags, let current = UInt32(exactly: vertex.texture.w),
                    current <= RenderPreviewIntegerLimit, RenderPreviewMetadata(current) == RenderPreviewMetadata(reference),
                    RenderPreviewBillboard(current) == RenderPreviewBillboard(reference)
                else { throw WorldError.invalid("Inconsistent preview face metadata") }
            }
            if RenderPreviewMetadata(reference) & RenderPreviewOverlay != 0 {
                overlays.append(contentsOf: face)
                if hasOrigins { overlayOrigins.append(faceOrigin) }
            } else if flags & RenderSurfaceBlend != 0 && RenderPreviewMode(reference) != RenderPreviewRemoved {
                blended.append(contentsOf: face)
                if hasOrigins { blendOrigins.append(faceOrigin) }
            } else {
                vertices.append(contentsOf: face)
                if hasOrigins { opaqueOrigins.append(faceOrigin) }
            }
        }
        guard let maskBuffer = mask.slots.withUnsafeBytes(allocateGeometryBuffer) else {
            throw WorldError.invalid("Metal preview mask allocation failed")
        }
        try check()
        let body = try geometryBuffer(vertices)
        try check()
        let overlay = try geometryBuffer(overlays)
        try check()
        var result = RenderPreview(
            geometry: body, overlays: overlay, origin: geometry.origin, entities: geometry.replacedEntities,
            maskedColumns: Set(geometry.replacedBlocks.map(\.column)).union(geometry.sourceMask?.blocks.map(\.column) ?? []),
            mask: (maskBuffer, UInt32(mask.slots.count), mask.origin), effects: geometry.effects,
            sourceMaskOrigin: mask.sourceOrigin, sourceMaskedColumns: Set(geometry.sourceMask?.blocks.map(\.column) ?? []))
        try check()
        result.translucent = try geometryBuffer(blended)
        try check()
        if hasOrigins, let origins = try geometryBuffer(opaqueOrigins + overlayOrigins + blendOrigins) {
            result.faceOrigins = (
                origins.buffer, opaqueOrigins.count * MemoryLayout<SIMD4<Int32>>.stride,
                (opaqueOrigins.count + overlayOrigins.count) * MemoryLayout<SIMD4<Int32>>.stride
            )
        }
        try check()
        result.billboards = try EntityBillboardBuffers.prepare(geometry.billboards, slots: RenderingResources.frameSlots, device: device)
        result.bounds = try [geometry.replacedBlocks, geometry.sourceMask?.blocks ?? []].compactMap { points in
            guard let first = points.first else { return nil }
            var visited = 0
            return try points.dropFirst().reduce(BlockSelection(first, first)) {
                if visited & 4095 == 0 { try check() }
                visited += 1
                return $0.union(BlockSelection($1, $1))
            }
        }
        if let translucent = result.translucent {
            result.blendOrder = try BlendOrder.preview(
                blended, buffer: translucent.buffer, slots: RenderingResources.frameSlots, device: device, billboards: geometry.billboards, partitioned: true,
                faceOrigins: blendOrigins,
                check: check)
        }
        return result
    }

    package func commitPreview(_ preview: RenderPreview, revision: UInt64, addresses: Set<ColumnAddress>, erasing: Bool = false) {
        guard !stopped,
            previewHandoffs.append(
                installedIsolationRevision == nil ? preview.bounds : [], revision: revision, addresses: addresses, retained: retained,
                installed: installedRevision,
                tone: erasing ? .removal : .change)
        else { return }
        committedPreview = (preview, revision, addresses)
        retireCommittedPreview()
    }

    package func commitPreviewBounds(_ bounds: [BlockSelection], revision: UInt64, addresses: Set<ColumnAddress>, erasing: Bool = false) {
        guard !stopped,
            previewHandoffs.append(
                bounds, revision: revision, addresses: addresses, retained: installedIsolationRevision == nil ? retained : addresses,
                installed: installedIsolationRevision == nil ? installedRevision : [:], tone: erasing ? .removal : .change)
        else {
            return
        }
        committedPreview = nil
        retireCommittedPreview()
    }

    private func retireCommittedPreview() {
        if let installedIsolationRevision {
            previewHandoffs.retire(through: installedIsolationRevision)
            if let committedPreview, committedPreview.revision <= installedIsolationRevision { self.committedPreview = nil }
            return
        }
        previewHandoffs.retire(retained: retained, installed: installedRevision)
        guard let committedPreview,
            committedPreview.addresses.intersection(retained).allSatisfy({ installedRevision[$0, default: 0] >= committedPreview.revision })
        else { return }
        self.committedPreview = nil
    }

    package var pendingPreviewBounds: [BlockSelection] { previewHandoffs.bounds() }

    private func maskEntities(_ entities: Set<Data>) {
        guard entities != maskedEntities else { return }
        maskedEntities = entities
        for address in self.geometry.keys {
            let part = self.geometry[address]!
            self.geometry[address]?.previewObjectRanges = EntityMeshRange.visible(part.entityRanges, count: part.objects?.count ?? 0, excluding: entities)
        }
    }

    package func setSceneObjects(_ value: SceneObjects?) throws {
        sceneObjects = nil
        guard let value else { return }
        try value.validate()
        let buffer = value.quads.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        guard let buffer else { throw WorldError.invalid("Unable to allocate the player model in Metal") }
        let sort = try objectBlend(value.quads, buffer: buffer)
        let size = buffer.length + (sort.order?.byteCount ?? 0) + sort.opaque.capacity * MemoryLayout<Range<Int>>.stride
        guard size <= max(0, byteLimit - bytes) else { throw WorldError.invalid("The player model exceeds the rendering memory budget") }
        sceneObjects = (buffer, value.quads.count, value.origin, sort.order, sort.opaque, size)
    }

    @discardableResult package func prepareBrush(_ settings: BrushSettings) async -> Bool {
        if brushGeometry?.settings == settings {
            requestedBrush = nil
            return false
        }
        guard requestedBrush != settings else { return false }
        requestedBrush = settings
        defer { if requestedBrush == settings { requestedBrush = nil } }
        guard let lines = try? await brushWork.run({ BrushFootprint.lines(settings) }), !lines.isEmpty, requestedBrush == settings,
            let buffer = lines.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        else { return false }
        brushGeometry = (settings, buffer, lines.count)
        return true
    }

    private static func cameraFrame(for submission: borrowing DrawableFrame, parallel: Bool, daylight: DaylightPreview?) -> CameraFrame {
        let camera = submission.camera
        let sy = camera.orthographicSpan.map { 2 / $0 } ?? 1 / CameraSnapshot.tangent
        let gridX = Float(camera.position.x.truncatingRemainder(dividingBy: 16))
        let gridZ = Float(camera.position.z.truncatingRemainder(dividingBy: 16))
        var frame = CameraFrame(
            right: SIMD4(camera.right, 0), up: SIMD4(camera.up, 0), forward: SIMD4(camera.forward, 0),
            projection: SIMD4(sy / camera.aspect, sy, parallel ? 1 / 4096 : 0.1, 0), clip: submission.clip, clip2: submission.clip2, fog: submission.fog,
            flags: submission.view.shaderFlags | (parallel ? RenderOrthographicProjection : 0), daylightLevel: submission.view.daylightLevel,
            gridOffset: SIMD2(gridX, gridZ))
        frame.viewport = SIMD4(Float(submission.texture.width), Float(submission.texture.height), 0, 0)
        if let bounds = submission.isolation, submission.isolatedTerrain == nil {
            let isolationBoundaryPadding: Float = 0.001
            frame.isolationLower = SIMD4(SIMD3<Float>(bounds.lower.vector - camera.position) - isolationBoundaryPadding, 0)
            frame.isolationEnabled = 1
            frame.isolationUpper = SIMD4(SIMD3<Float>(bounds.upper.vector + 1 - camera.position) + isolationBoundaryPadding, 0)
        }
        if let daylight, frame.fog.w > 0 {
            frame.fog.x *= daylight.brightness
            frame.fog.y *= daylight.brightness
            frame.fog.z *= daylight.brightness
        }
        return frame
    }

    private func drawWeather(
        _ camera: borrowing CameraSnapshot, geometry: borrowing [ColumnAddress: Geometry], encoder: any MTLRenderCommandEncoder
    ) -> Int {
        guard atmosphere.beginWeather(encoder, depth: depthRead) else { return 0 }
        let center = ColumnAddress(x: Int(floor(camera.position.x / 16)), z: Int(floor(camera.position.z / 16)))
        var count = 0
        for address in [center] + center.neighbors {
            guard let weather = geometry[address]?.weather else { continue }
            count += weather.count
            var origin = SIMD4<Float>(Float(Double(address.x * 16) - camera.position.x), 0, Float(Double(address.z * 16) - camera.position.z), 0)
            encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setVertexBuffer(weather.buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: weather.count)
        }
        return count
    }

    private func encodeCapture(_ target: any MTLTexture, command: any MTLCommandBuffer, hasTerrain: Bool) -> FrameCapture? {
        guard let path = captureURL, !captureInFlight, hasTerrain else { return nil }
        let width = target.width
        let height = target.height
        let stride = ((width * 4 + 255) / 256) * 256
        guard let buffer = device.makeBuffer(length: stride * height, options: .storageModeShared), let blit = command.makeBlitCommandEncoder() else {
            captureError = "Unable to allocate frame capture"
            captureURL = nil
            return nil
        }
        blit.copy(
            from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: buffer, destinationOffset: 0, destinationBytesPerRow: stride, destinationBytesPerImage: stride * height)
        blit.endEncoding()
        captureInFlight = true
        captureURL = nil
        return FrameCapture(buffer: buffer, width: width, height: height, stride: stride, path: path)
    }

    private func prepareInteractionGeometry(_ submission: borrowing DrawableFrame) -> String? {
        terrainHoverGeometry.prepare(submission.brush, device: device)
        let strokeOutline = submission.strokeOutline
        let entityStroke = submission.entityStroke
        if strokeOutline?.id != strokeGeometry?.id {
            strokeGeometry = nil
            if let outline = strokeOutline {
                guard let buffer = outline.lines.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
                else {
                    return "Unable to allocate the terrain stroke outline"
                }
                strokeGeometry = (outline.id, buffer, outline.lines.count)
                strokeOutlineUploads += 1
            }
        }
        if entityStroke?.id != entityStrokeGeometry?.id || entityStroke?.count != entityStrokeGeometry?.count {
            entityStrokeGeometry = nil
            if let markers = entityStroke, markers.count > 0 {
                guard let buffer = markers.bounds.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
                else {
                    return "Unable to allocate the object stroke markers"
                }
                entityStrokeGeometry = (markers.id, buffer, markers.count)
                entityStrokeUploads += 1
            }
        }
        return nil
    }

    private static func frameContext(for submission: borrowing DrawableFrame, width: Int, height: Int) -> FrameContext {
        let view = submission.view
        let weather = view.effectiveWeather.environment(submission.worldEnvironment)
        return FrameContext(
            lighting: view.isWorldLighting ? "World" : "Editor", savedLight: view.savedLighting == true,
            weather: view.isWorldLighting && weather?.raining == true ? weather?.thundering == true ? "Thunder" : "Rain" : "Clear",
            clouds: view.isWorldLighting && view.clouds != false, width: width, height: height, dayTime: view.dayTime,
            visibleWidth: submission.visibleArea?.z ?? width, terrainPath: submission.referenceTerrain ? "reference" : "optimized",
            scene: submission.isolation != nil ? "Isolate" : submission.bounds != nil ? "Structure" : "World",
            isolationReady: submission.isolation == nil ? nil : submission.isolatedTerrain != nil, presentation: submission.presentationState,
            activity: submission.presentationActivity, targetFPS: submission.targetFPS, primary: submission.presentationIsPrimary)
    }

    private typealias VisibleGeometry = (address: ColumnAddress, part: Geometry)

    private func visibleGeometry(
        for submission: borrowing DrawableFrame, in sceneGeometry: [ColumnAddress: Geometry]
    ) -> [VisibleGeometry] {
        let camera = submission.camera
        let width = submission.texture.width
        let culling =
            submission.visibleArea.map { area in
                CameraSnapshot(
                    position: camera.position, forward: camera.forward, aspect: camera.aspect, inputAt: nil, orthographicSpan: camera.orthographicSpan,
                    visibleHorizontal: SIMD2(Float(area.x) / Float(width) * 2 - 1, Float(area.x + area.z) / Float(width) * 2 - 1))
            } ?? camera
        func distance(_ address: ColumnAddress) -> Double {
            let dx = Double(address.x * 16 + 8) - camera.position.x
            let dz = Double(address.z * 16 + 8) - camera.position.z
            return dx * dx + dz * dz
        }
        let addresses =
            submission.isolation == nil
            ? drawOrder.ordered(sceneGeometry.keys, at: camera.position)
            : sceneGeometry.keys.sorted { distance($0) < distance($1) }
        return addresses.compactMap { address -> VisibleGeometry? in
            guard let part = sceneGeometry[address] else { return nil }
            guard part.bytes > 0, culling.intersects(address, minimumY: part.minimumY, maximumY: part.maximumY, margin: part.margin) else { return nil }
            return (address, part)
        }
    }

    private func drawEffectPreviews(
        _ submission: borrowing DrawableFrame, preview: RenderPreview?,
        visible ordered: [VisibleGeometry], encoder: any MTLRenderCommandEncoder, slot: Int
    ) -> Int {
        let camera = submission.camera
        let effectTime = submission.effectTime
        let frameTime = submission.time
        let rotation = submission.previewRotation
        let translation = submission.previewTranslation
        let visibleKeys = submission.visibleEntityKeys
        guard submission.view.effectPreviews != false else { return 0 }
        var active = Array((preview?.effects ?? []).prefix(EntityEffect.frameLimit))
        if translation != .zero { active = active.map { $0.translated(translation) } }
        if let rotation { active = active.map { $0.translated(rotation.point($0.position) - $0.position) } }
        var seen = Set<Data>()
        for column in ordered where active.count < EntityEffect.frameLimit {
            for effect in column.part.effects where active.count < EntityEffect.frameLimit {
                guard preview?.entities.contains(effect.key) != true,
                    visibleKeys?.contains(effect.key) != false,
                    seen.insert(effect.key).inserted
                else { continue }
                active.append(effect)
            }
        }
        encoder.pushDebugGroup("Effect previews")
        effects.draw(
            active, encoder: encoder, camera: camera, slot: slot, time: effectTime ?? frameTime ?? CACurrentMediaTime() - animationStart,
            depth: depthRead)
        encoder.popDebugGroup()
        return active.count
    }

    private struct GeometryDrawing {
        let frame: CameraFrame
        let previewCamera: CameraFrame
        let previewYaw: Float
        let previewSpace: RenderPreviewSpace
        let maskOrigin: BlockPosition
        let supportsCompact: Bool
        let slot: Int
        let preview: RenderPreview?
        let columns: [VisibleGeometry]
    }

    private typealias BlendEntry = (source: BlendSource, address: ColumnAddress, part: Geometry?, order: BlendDraw)

    private func prepareGeometryDrawing(
        for submission: borrowing DrawableFrame, frame: CameraFrame, preview: RenderPreview?, columns: [VisibleGeometry], slot: Int
    ) -> GeometryDrawing {
        let camera = submission.camera
        let mask = preview?.mask
        let maskOrigin = preview?.sourceMaskOrigin != nil ? BlockPosition.containingIfValid(camera.position) ?? mask?.origin ?? .zero : mask?.origin ?? .zero
        let referenceTerrain = submission.referenceTerrain
        let hasClip = submission.clip != .zero
        let hasSecondClip = submission.clip2 != .zero
        let isIsolated = submission.isolation != nil
        let isolationReady = submission.isolatedTerrain != nil
        let supportsCompact = !referenceTerrain && !hasClip && !hasSecondClip && (!isIsolated || isolationReady)
        var previewCamera = frame
        previewCamera.isolationEnabled = 0
        let previewYaw = Float((submission.previewRotation?.radians ?? 0).truncatingRemainder(dividingBy: 2 * .pi))
        preview?.billboards?.update(slot: slot, forward: camera.forward, parentYaw: previewYaw)
        if let rotation = submission.previewRotation {
            let center = rotation.center - camera.position
            previewCamera.previewRotation = SIMD4(Float(center.x), Float(center.z), Float(cos(rotation.radians)), Float(sin(rotation.radians)))
        }
        let previewSpace = Self.previewSpace(
            origin: preview?.origin ?? .zero, eye: camera.position, translation: submission.previewTranslation, hasOrigins: preview?.faceOrigins != nil)
        return GeometryDrawing(
            frame: frame, previewCamera: previewCamera, previewYaw: previewYaw, previewSpace: previewSpace,
            maskOrigin: maskOrigin, supportsCompact: supportsCompact, slot: slot, preview: preview, columns: columns)
    }

    private static func previewSpace(origin: BlockPosition, eye: SIMD3<Double>, translation: SIMD3<Double>, hasOrigins: Bool) -> RenderPreviewSpace {
        let anchor = SIMD3(floor(eye.x), floor(eye.y), floor(eye.z))
        let delta = origin.vector - anchor
        if let x = Int32(exactly: delta.x), let y = Int32(exactly: delta.y), let z = Int32(exactly: delta.z) {
            return RenderPreviewSpace(origin: SIMD4(x, y, z, hasOrigins ? 1 : 0), fraction: SIMD4(SIMD3<Float>(anchor - eye + translation), 0))
        }
        return RenderPreviewSpace(origin: SIMD4(0, 0, 0, hasOrigins ? 1 : 0), fraction: SIMD4(SIMD3<Float>(origin.vector - eye + translation), 0))
    }

    private func bindGeometry(_ drawing: borrowing GeometryDrawing, encoder: any MTLRenderCommandEncoder) {
        let slot = drawing.slot
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentTexture(portalSky, index: 5)
        encoder.setFragmentTexture(portalSurface, index: 6)
        encoder.setFragmentBuffer(animationBuffers[slot], offset: 0, index: 0)
        encoder.setFragmentTexture(blendMipTexture, index: 7)
        encoder.setFragmentTexture(texture, index: 1)
        bindEntityBillboards(nil, slot: slot, encoder: encoder)
        let mask = drawing.preview?.mask
        let maskOrigin = drawing.maskOrigin
        func offset(from origin: BlockPosition) -> SIMD4<Int32> {
            SIMD4(Int32(maskOrigin.x - origin.x), Int32(maskOrigin.y - origin.y), Int32(maskOrigin.z - origin.z), 1)
        }
        var maskOffsets = (offset(from: mask?.origin ?? maskOrigin), drawing.preview?.sourceMaskOrigin.map(offset) ?? SIMD4<Int32>.zero)
        var maskSize = mask?.count ?? 0
        encoder.setFragmentBuffer(mask?.buffer ?? uniforms[slot], offset: 0, index: 2)
        encoder.setFragmentBytes(&maskSize, length: MemoryLayout<UInt32>.size, index: 3)
        encoder.setFragmentBytes(&maskOffsets, length: MemoryLayout<(SIMD4<Int32>, SIMD4<Int32>)>.stride, index: 4)
        var emptyMaskOffset = SIMD4<Float>.zero
        encoder.setVertexBytes(&emptyMaskOffset, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
    }

    private func bindEntityBillboards(_ billboards: EntityBillboardBuffers?, slot: Int, encoder: any MTLRenderCommandEncoder) {
        encoder.setVertexBuffer(billboards?.buffers[slot] ?? models, offset: 0, index: 3)
    }

    private func drawQuads(_ buffer: any MTLBuffer, count: Int, first: Int = 0, stride: Int, encoder: any MTLRenderCommandEncoder) -> Int {
        var drawn = 0
        var calls = 0
        while drawn < count {
            let number = min(Self.quadsPerDraw, count - drawn)
            encoder.setVertexBuffer(buffer, offset: (first + drawn) * stride, index: 0)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: number * 6, indexType: .uint16, indexBuffer: quadIndices, indexBufferOffset: 0)
            drawn += number
            calls += 1
        }
        return calls
    }

    private func drawSorted(_ buffer: any MTLBuffer, order: BlendDraw, range: Range<Int>, encoder: any MTLRenderCommandEncoder) -> Int {
        var drawn = 0
        var calls = 0
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        while drawn < range.count {
            let count = min(Self.quadsPerDraw, range.count - drawn)
            encoder.setVertexBuffer(order.buffer, offset: (range.lowerBound + drawn) * 4, index: 6)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: count * 6, indexType: .uint16, indexBuffer: quadIndices, indexBufferOffset: 0)
            drawn += count
            calls += 1
        }
        return calls
    }

    private func visibleRanges(_ geometry: Geometry, count: Int, in submission: borrowing DrawableFrame, preview: RenderPreview?) -> [Range<
        Int
    >]? {
        var excluded = preview?.entities ?? []
        if let keys = submission.visibleEntityKeys {
            excluded.formUnion(geometry.entityRanges.filter { !keys.contains($0.key) }.map(\.key))
            return EntityMeshRange.visible(geometry.entityRanges, count: count, excluding: excluded)
        }
        let hasIsolatedGeometry = submission.isolatedTerrain != nil
        return hasIsolatedGeometry
            ? EntityMeshRange.visible(geometry.entityRanges, count: count, excluding: excluded) : geometry.previewObjectRanges
    }

    private static func columnOrigin(_ address: ColumnAddress, terrain: Bool = false, camera: CameraSnapshot) -> SIMD4<Float> {
        if terrain {
            let anchorX = camera.position.x - camera.position.x.truncatingRemainder(dividingBy: 16)
            let anchorZ = camera.position.z - camera.position.z.truncatingRemainder(dividingBy: 16)
            return SIMD4(Float(Double(address.x * 16) - anchorX), Float(-camera.position.y), Float(Double(address.z * 16) - anchorZ), 1)
        }
        return SIMD4(Float(Double(address.x * 16) - camera.position.x), Float(-camera.position.y), Float(Double(address.z * 16) - camera.position.z), 0)
    }

    private func drawPreview(
        _ drawing: borrowing GeometryDrawing, encoder: any MTLRenderCommandEncoder, sample: inout RuntimeFrame,
        order: BlendDraw? = nil, range: Range<Int>? = nil
    ) {
        guard let ready = drawing.preview else { return }
        let slot = drawing.slot
        var previewCamera = drawing.previewCamera
        var space = drawing.previewSpace
        encoder.setVertexBytes(&previewCamera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setFragmentBytes(&previewCamera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setVertexBytes(&space, length: MemoryLayout<RenderPreviewSpace>.stride, index: 2)
        bindEntityBillboards(ready.billboards, slot: slot, encoder: encoder)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentTexture(objectTexture, index: 1)
        encoder.setCullMode(.none)
        if let order, let part = ready.translucent {
            let range = range ?? 0..<order.count
            encoder.setRenderPipelineState(previewBlendPipeline)
            encoder.setDepthStencilState(blendDepthRead)
            encoder.setVertexBuffer(part.buffer, offset: 0, index: 0)
            encoder.setVertexBuffer(ready.faceOrigins?.buffer ?? models, offset: ready.faceOrigins?.translucent ?? 0, index: 7)
            encoder.setVertexBuffer(order.buffer, offset: range.lowerBound * 4, index: 6)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: range.count * 6)
            sample.drawCalls += 1
            sample.quads += range.count
        } else {
            encoder.setRenderPipelineState(previewPipeline)
            for (part, overlay) in [(ready.geometry, false), (ready.overlays, true)] {
                guard let part else { continue }
                encoder.setDepthStencilState(overlay ? depthRead : depthWrite)
                encoder.setDepthBias(overlay ? 4 : 0, slopeScale: 0, clamp: 0.000001)
                encoder.setVertexBuffer(part.buffer, offset: 0, index: 0)
                encoder.setVertexBuffer(ready.faceOrigins?.buffer ?? models, offset: overlay ? ready.faceOrigins?.overlays ?? 0 : 0, index: 7)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: part.count)
                sample.drawCalls += 1
                sample.quads += part.count / 6
            }
        }
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        encoder.setVertexBuffer(uniforms[slot], offset: 0, index: 1)
        encoder.setFragmentBuffer(uniforms[slot], offset: 0, index: 1)
        encoder.setFragmentTexture(texture, index: 1)
    }

    private func drawOpaqueGeometry(
        _ submission: borrowing DrawableFrame, drawing: borrowing GeometryDrawing, encoder: any MTLRenderCommandEncoder,
        sample: inout RuntimeFrame, stage: (FrameStage, inout RuntimeFrame) -> Void
    ) {
        let camera = submission.camera
        let includesSceneObjects = submission.isolation == nil ? true : submission.isolatesSceneObjects
        let showsCreatures = submission.view.showsCreatures
        let referenceTerrain = submission.referenceTerrain
        let preview = drawing.preview
        let ordered = drawing.columns
        let slot = drawing.slot
        let supportsCompact = drawing.supportsCompact
        let mask = preview?.mask
        let maskOrigin = drawing.maskOrigin
        var maskSize = mask?.count ?? 0
        let compactObjects = supportsCompact && maskSize == 0 && showsCreatures
        let compactOpaque = submission.view.surfaceGrid ? gridOpaquePipeline : compactOpaquePipeline
        for passIndex in GeometryPass.terrain.rawValue..<(GeometryPass.objects.rawValue + 1) {
            let overlay = passIndex == GeometryPass.overlays.rawValue
            let objects = passIndex == GeometryPass.objects.rawValue
            if objects, let actor = sceneObjects, includesSceneObjects {
                encoder.setVertexBuffer(uniforms[slot], offset: 0, index: 1)
                encoder.setRenderPipelineState(compactObjects ? compactObjectPipeline : objectPipeline)
                encoder.setDepthStencilState(depthWrite)
                encoder.setCullMode(.none)
                encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
                encoder.setFragmentTexture(objectTexture, index: 0)
                var origin = SIMD4(SIMD3<Float>(actor.origin.vector - camera.position), 0)
                encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                bindEntityBillboards(nil, slot: slot, encoder: encoder)
                var emptyMaskSize: UInt32 = 0
                var maskOffset = SIMD4<Float>.zero
                encoder.setFragmentBytes(&emptyMaskSize, length: MemoryLayout<UInt32>.size, index: 3)
                encoder.setVertexBytes(&maskOffset, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
                for range in actor.order == nil ? [0..<actor.count] : actor.opaque {
                    sample.drawCalls += drawQuads(
                        actor.buffer, count: range.count, first: range.lowerBound, stride: MemoryLayout<ObjectQuad>.stride, encoder: encoder)
                    sample.quads += range.count
                }
                encoder.setFragmentBytes(&maskSize, length: MemoryLayout<UInt32>.size, index: 3)
            }
            encoder.setCullMode(objects ? .none : .back)
            encoder.setFragmentTexture(objects ? objectTexture : texture, index: 0)
            var currentCompact: Bool?
            encoder.setDepthStencilState(overlay ? depthRead : depthWrite)
            encoder.setDepthBias(overlay ? 4 : 0, slopeScale: 0, clamp: 0.000001)
            for column in ordered {
                let address = column.address
                let geometry = column.part
                guard let part = objects ? geometry.objects : overlay ? geometry.overlays : geometry.opaque else { continue }
                bindEntityBillboards(objects ? geometry.billboards : nil, slot: slot, encoder: encoder)
                let columnCompact = supportsCompact && preview?.maskedColumns.contains(address) != true && (!objects || showsCreatures)
                if currentCompact != columnCompact {
                    encoder.setRenderPipelineState(
                        objects ? columnCompact ? compactObjectPipeline : objectPipeline : columnCompact ? compactOpaque : opaquePipeline)
                    currentCompact = columnCompact
                }
                var origin = Self.columnOrigin(address, terrain: !objects, camera: camera)
                encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                if !columnCompact && (mask != nil || referenceTerrain) {
                    var maskOffset = SIMD4<Float>(Float(address.x * 16 - maskOrigin.x), Float(-maskOrigin.y), Float(address.z * 16 - maskOrigin.z), 0)
                    encoder.setVertexBytes(&maskOffset, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
                }
                if objects {
                    for range in visibleRanges(geometry, count: part.count, in: submission, preview: preview) ?? [0..<part.count] {
                        for segment in geometry.objectOrder == nil ? [range] : geometry.opaqueObjectRanges {
                            let lower = max(range.lowerBound, segment.lowerBound)
                            let upper = min(range.upperBound, segment.upperBound)
                            guard lower < upper else { continue }
                            sample.drawCalls += drawQuads(
                                part.buffer, count: upper - lower, first: lower, stride: MemoryLayout<ObjectQuad>.stride, encoder: encoder)
                            sample.quads += upper - lower
                        }
                    }
                } else {
                    sample.drawCalls += drawQuads(part.buffer, count: part.count, stride: MemoryLayout<TerrainQuad>.stride, encoder: encoder)
                    sample.quads += part.count
                }
            }
            stage(objects ? .objects : .terrain, &sample)
        }
    }

    private func prepareBlendOrders(
        _ submission: borrowing DrawableFrame, drawing: borrowing GeometryDrawing, columns blendColumns: BlendColumnOrder
    ) -> [BlendEntry] {
        let camera = submission.camera
        let includesSceneObjects = submission.isolation == nil ? true : submission.isolatesSceneObjects
        let showsCreatures = submission.view.showsCreatures
        let frame = drawing.frame
        let preview = drawing.preview
        let ordered = drawing.columns
        let slot = drawing.slot
        let previewSpace = drawing.previewSpace
        let previewCamera = drawing.previewCamera
        var blends: [BlendEntry] = []
        for column in ordered {
            let geometry = column.part
            guard let order = geometry.objectOrder else { continue }
            let origin = Self.columnOrigin(column.address, camera: camera)
            let ranges = visibleRanges(geometry, count: geometry.objects?.count ?? 0, in: submission, preview: preview)
            let quads = geometry.objects?.buffer.contents().assumingMemoryBound(to: ObjectQuad.self)
            if let sorted = order.ordered(
                slot: slot, origin: SIMD3(origin.x, origin.y, origin.z), camera: frame,
                visible: { index in
                    (showsCreatures || quads?[index].isCreature != true) && (ranges?.contains { $0.contains(index) } ?? true)
                }, transforms: geometry.billboards?.transforms(slot: slot),
                column: column.address, columns: blendColumns)
            {
                blends.append((.objects, column.address, geometry, sorted))
                lastTransparencySortCPU += sorted.cpuMilliseconds
            }
        }
        if let actor = sceneObjects, includesSceneObjects,
            let sorted = actor.order?.ordered(
                slot: slot, origin: SIMD3<Float>(actor.origin.vector - camera.position), camera: frame, column: actor.origin.column, columns: blendColumns)
        {
            blends.append((.sceneObjects, actor.origin.column, nil, sorted))
            lastTransparencySortCPU += sorted.cpuMilliseconds
        }
        if let sorted = preview?.blendOrder?.ordered(
            slot: slot, origin: .zero, camera: previewCamera,
            transforms: preview?.billboards?.transforms(slot: slot),
            column: preview?.origin.column ?? .init(x: 0, z: 0), columns: blendColumns, space: previewSpace)
        {
            blends.append((.preview, preview?.origin.column ?? .init(x: 0, z: 0), nil, sorted))
            lastTransparencySortCPU += sorted.cpuMilliseconds
        }
        let mixedColumns = Set(blends.flatMap { $0.order.batches.map(\.column) })
        for column in ordered {
            guard let order = column.part.terrainOrder else { continue }
            let origin = Self.columnOrigin(column.address, camera: camera)
            let masked = preview?.maskedColumns.contains(column.address) == true
            let quads = column.part.translucent?.buffer.contents().assumingMemoryBound(to: TerrainQuad.self)
            let visible: ((Int) -> Bool)? = masked ? { index in quads.map { preview?.replaces($0[index], at: column.address) != true } ?? true } : nil
            if let sorted = order.ordered(
                slot: slot, origin: SIMD3(origin.x, origin.y, origin.z), camera: frame, visible: visible,
                reuse: mixedColumns.contains(column.address) ? .stationary : .terrain, column: column.address)
            {
                blends.append((.terrain, column.address, column.part, sorted))
                lastTransparencySortCPU += sorted.cpuMilliseconds
            }
        }
        return blends
    }

    private func drawBlendedGeometry(
        _ submission: borrowing DrawableFrame, drawing: borrowing GeometryDrawing, encoder: any MTLRenderCommandEncoder,
        sample: inout RuntimeFrame, stage: (FrameStage, inout RuntimeFrame) -> Void
    ) {
        let camera = submission.camera
        let showsCreatures = submission.view.showsCreatures
        let frame = drawing.frame
        let preview = drawing.preview
        let slot = drawing.slot
        let supportsCompact = drawing.supportsCompact
        let mask = preview?.mask
        let maskOrigin = drawing.maskOrigin
        var maskSize = mask?.count ?? 0
        let compactObjects = supportsCompact && maskSize == 0 && showsCreatures
        let compactWater = submission.view.surfaceGrid ? gridWaterPipeline : compactWaterPipeline
        let blendColumns = BlendColumnOrder(
            eye: camera.position, forward: camera.forward, parallel: frame.flags & RenderOrthographicProjection != 0)
        let blends = prepareBlendOrders(submission, drawing: drawing, columns: blendColumns)
        let planStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let plan = BlendPlan.ordered(blends.map { .init(draw: $0.order, rank: $0.source.rawValue, owner: $0.address) }, columns: blendColumns)
        lastTransparencySortCPU += Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - planStart) / 1_000_000
        for segment in plan {
            let blend = blends[segment.source]
            if blend.source == .preview {
                drawPreview(drawing, encoder: encoder, sample: &sample, order: blend.order, range: segment.range)
                stage(.preview, &sample)
                continue
            }
            let objects = blend.source != .terrain
            encoder.setDepthStencilState(blendDepthRead)
            encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
            encoder.setCullMode(.none)
            encoder.setFragmentTexture(objects ? objectTexture : texture, index: 0)
            encoder.setFragmentTexture(texture, index: 1)
            let buffer: any MTLBuffer
            if let geometry = blend.part, let part = objects ? geometry.objects : geometry.translucent {
                buffer = part.buffer
                let compact = supportsCompact && preview?.maskedColumns.contains(blend.address) != true && (!objects || showsCreatures)
                encoder.setRenderPipelineState(objects ? compact ? compactObjectBlendPipeline : objectBlendPipeline : compact ? compactWater : waterPipeline)
                bindEntityBillboards(objects ? geometry.billboards : nil, slot: slot, encoder: encoder)
                var origin = Self.columnOrigin(blend.address, terrain: !objects, camera: camera)
                encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setFragmentBytes(&maskSize, length: MemoryLayout<UInt32>.size, index: 3)
                var maskOffset = SIMD4<Float>(Float(blend.address.x * 16 - maskOrigin.x), Float(-maskOrigin.y), Float(blend.address.z * 16 - maskOrigin.z), 0)
                encoder.setVertexBytes(&maskOffset, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
            } else if let actor = sceneObjects, blend.source == .sceneObjects {
                encoder.setVertexBuffer(uniforms[slot], offset: 0, index: 1)
                buffer = actor.buffer
                encoder.setRenderPipelineState(compactObjects ? compactObjectBlendPipeline : objectBlendPipeline)
                bindEntityBillboards(nil, slot: slot, encoder: encoder)
                var origin = SIMD4(SIMD3<Float>(actor.origin.vector - camera.position), 0)
                var maskOffset = SIMD4<Float>.zero
                var emptyMaskSize: UInt32 = 0
                encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setFragmentBytes(&emptyMaskSize, length: MemoryLayout<UInt32>.size, index: 3)
                encoder.setVertexBytes(&maskOffset, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
            } else {
                continue
            }
            sample.drawCalls += drawSorted(buffer, order: blend.order, range: segment.range, encoder: encoder)
            sample.quads += segment.range.count
            stage(objects ? .objects : .terrain, &sample)
        }
    }

    private func drawGeometry(
        _ submission: borrowing DrawableFrame, drawing: borrowing GeometryDrawing, encoder: any MTLRenderCommandEncoder,
        sample: inout RuntimeFrame, stage: (FrameStage, inout RuntimeFrame) -> Void
    ) {
        bindGeometry(drawing, encoder: encoder)
        sample.visibleColumns = drawing.columns.count
        encoder.pushDebugGroup("Terrain and objects")
        drawOpaqueGeometry(submission, drawing: drawing, encoder: encoder, sample: &sample, stage: stage)
        drawPreview(drawing, encoder: encoder, sample: &sample)
        drawBuildPlane(submission, encoder: encoder)
        stage(.preview, &sample)
        drawBlendedGeometry(submission, drawing: drawing, encoder: encoder, sample: &sample, stage: stage)
        encoder.popDebugGroup()
    }

    private func sceneCamera(for submission: borrowing DrawableFrame, slot: Int, daylight: DaylightPreview?) -> CameraFrame {
        let camera = submission.camera
        let parallel = camera.orthographicSpan != nil
        var frame = Self.cameraFrame(for: submission, parallel: parallel, daylight: daylight)
        let atmosphereState = atmosphere.prepare(submission, slot: slot, elapsed: CACurrentMediaTime() - animationStart)
        if !submission.dimensionID.isEmpty, atmosphereState.dimension.sky == .unknown {
            if frame.flags & RenderSavedLighting != 0 { frame.flags &= ~RenderDaylightPreview }
            frame.flags &= ~RenderSavedLighting
        } else if submission.dimensionID == "minecraft:overworld", atmosphereState.dimension.sky == .overworld,
            atmosphereState.dimension.hasSkylight, submission.view.isWorldLighting, frame.flags & RenderSavedLighting != 0
        {
            frame.flags |= RenderOverworldSkyFallback
        }
        if submission.view.isWorldLighting, submission.view.distanceFog != false, !submission.dimensionID.isEmpty, !parallel, frame.fog.w <= 0 {
            let color = atmosphereState.fog
            frame.fog = SIMD4(pow(color.x, 2.2), pow(color.y, 2.2), pow(color.z, 2.2), 1 / (atmosphereState.fogEnd - atmosphereState.fogStart))
            frame.fogStart = atmosphereState.fogStart
        }
        return frame
    }

    private func prepareSceneGeometry(
        for submission: borrowing DrawableFrame, in sceneGeometry: borrowing [ColumnAddress: Geometry], slot: Int,
        sample: inout RuntimeFrame
    ) -> [VisibleGeometry] {
        let camera = submission.camera
        let ordered = visibleGeometry(for: submission, in: sceneGeometry)
        sample.missingLightColumns = ordered.reduce(0) { $0 + ($1.part.missingSavedLight ? 1 : 0) }
        for column in ordered {
            column.part.billboards?.update(slot: slot, forward: camera.forward)
        }
        return ordered
    }

    private static func scenePass(
        for submission: borrowing DrawableFrame, depth: any MTLTexture, frame: borrowing CameraFrame, daylight: DaylightPreview?
    ) -> MTLRenderPassDescriptor {
        let target = submission.texture
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let sky = daylight?.sky ?? RenderingResources.editorSky
        pass.colorAttachments[0].clearColor =
            frame.fog.w > 0 ? MTLClearColorMake(Double(frame.fog.x), Double(frame.fog.y), Double(frame.fog.z), 1) : MTLClearColorMake(sky.x, sky.y, sky.z, 1)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = submission.volumeOverlay == nil ? .dontCare : .store
        pass.depthAttachment.clearDepth = 0
        return pass
    }

    private func bindSceneEncoder(_ encoder: any MTLRenderCommandEncoder, submission: borrowing DrawableFrame, slot: Int) {
        let width = submission.texture.width
        let height = submission.texture.height
        encoder.setFrontFacing(.counterClockwise)
        if let area = submission.visibleArea {
            let x = max(0, min(width - 1, area.x))
            let y = max(0, min(height - 1, area.y))
            encoder.setScissorRect(MTLScissorRect(x: x, y: y, width: max(1, min(width - x, area.z)), height: max(1, min(height - y, area.w))))
        }
        encoder.setVertexBuffer(uniforms[slot], offset: 0, index: 1)
        encoder.setFragmentBuffer(uniforms[slot], offset: 0, index: 1)
    }

    private func drawSceneGuides(
        _ submission: borrowing DrawableFrame, command: any MTLCommandBuffer, drawing: borrowing GeometryDrawing, acceptedRevision: UInt64?,
        previewInstalled: Bool, sample: inout RuntimeFrame
    ) throws {
        let slot = drawing.slot
        let entityMask = try entityOutlines.encodeMask(
            submission, command: command, materials: materialResources, sceneCamera: drawing.frame,
            previewCamera: drawing.preview == nil ? nil : drawing.previewCamera, previewYaw: drawing.previewYaw,
            animation: animationBuffers[slot], slot: slot, previewInstalled: previewInstalled)
        let showsHandoffs = submission.showsPendingEdits && previewHandoffs.count > 0
        guard submission.hasSceneGuides || showsHandoffs || entityMask != nil else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = submission.texture
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw WorldError.invalid("Unable to encode scene guides")
        }
        encoder.label = "Selection and guides"
        bindSceneEncoder(encoder, submission: submission, slot: slot)
        encoder.setCullMode(.none)
        drawGuideLines(submission, encoder: encoder, slot: slot)
        drawSelectionBounds(submission, encoder: encoder, hasPreview: drawing.preview != nil, acceptedRevision: acceptedRevision)
        drawInteractionOutlines(submission, encoder: encoder, slot: slot)
        if let entityMask {
            let composited = entityOutlines.composite(entityMask, visibleArea: submission.visibleArea, encoder: encoder)
            sample.drawCalls += entityMask.draws + (composited ? 1 : 0)
            sample.quads += entityMask.faces
        }
        encoder.endEncoding()
    }

    private func submitFrame(
        _ submission: borrowing DrawableFrame, command: any MTLCommandBuffer, slot: Int, capture: FrameCapture?, hasTerrain: Bool,
        sample: inout RuntimeFrame, start: Double?, completion: (@Sendable (Double, String?) -> Void)?
    ) {
        let terrain = hasTerrain
        let inputAt = submission.camera.inputAt
        let captured = capture
        let context = sample.context
        var frameID: UInt64?
        if let start {
            sample.timing = FrameTiming(
                callbackAt: submission.callbackAt, requestedAt: submission.requestedAt, encodingStartedAt: start,
                submissionDeadline: submission.displayDeadline, targetPresentationAt: submission.targetPresentationAt)
            frameID = runtime.record(sample)
        }
        let recordedID = frameID
        if metrics.mode != .off {
            let presentationID = submission.presentationID
            submission.drawable?.addPresentedHandler { [weak self] shown in
                let time = shown.presentedTime
                Task {
                    await self?.presented(at: time, terrain: terrain, inputAt: inputAt, context: context, presentationID: presentationID, frameID: recordedID)
                }
            }
        }
        command.addCompletedHandler { [weak self] completed in
            let callbackAt = recordedID == nil ? 0 : CACurrentMediaTime()
            let gpuStart = completed.gpuStartTime
            let gpuEnd = completed.gpuEndTime
            let error = completed.error?.localizedDescription
            Task {
                await self?.completed(
                    slot: slot, gpuStart: gpuStart, gpuEnd: gpuEnd, callbackAt: callbackAt, capture: captured, error: error, frameID: recordedID)
                completion?((gpuEnd - gpuStart) * 1000, error)
            }
        }
        if let drawable = submission.drawable { command.present(drawable) }
        let commitStart = frameID.map { _ in CACurrentMediaTime() }
        command.commit()
        if let frameID, let commitStart { runtime.committed(frameID: frameID, startedAt: commitStart, finishedAt: CACurrentMediaTime()) }
        if let start { metrics.cpu.append((CACurrentMediaTime() - start) * 1000) }
    }

    package func draw(_ requested: DrawableFrame, completion: (@Sendable (Double, String?) -> Void)? = nil) {
        _ = drawReportingEffects(requested, completion: completion)
    }

    package func renderTexture(_ frame: DrawableFrame) async throws {
        guard frame.drawable == nil else { throw WorldError.invalid("Offscreen rendering requires a texture without a drawable") }
        while freeSlots.isEmpty, !stopped, !Task.isCancelled {
            await withCheckedContinuation { sceneSlotWaiters.append($0) }
        }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        try await renderToCompletion(frame)
    }

    package func renderIfSlotAvailable(_ frame: DrawableFrame) async throws -> FrameRenderResult {
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        guard !freeSlots.isEmpty else {
            deferSceneFrame(frame)
            frame.encoded?()
            return .deferred
        }
        try await renderToCompletion(frame)
        return .completed
    }

    private func renderToCompletion(_ frame: DrawableFrame) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            draw(frame) { _, error in
                if let error { done.resume(throwing: WorldError.invalid(error)) } else { done.resume() }
            }
        }
    }

    private func deferSceneFrame(_ frame: borrowing DrawableFrame) {
        if metrics.mode != .off { runtime.missed(gpu: true) }
        if let retry = frame.retry { sceneRedraws[retry.owner] = retry.ready }
    }

    private func notifySceneSlotAvailable() {
        let waiters = sceneSlotWaiters
        sceneSlotWaiters.removeAll(keepingCapacity: true)
        for waiter in waiters { waiter.resume() }
        let redraws = sceneRedraws
        sceneRedraws.removeAll(keepingCapacity: true)
        for redraw in redraws.values { redraw() }
    }

    package func drawReportingEffects(_ requested: DrawableFrame, completion: (@Sendable (Double, String?) -> Void)? = nil) -> Bool? {
        var submission = requested
        defer { submission.encoded?() }
        if submission.presentationIsPrimary { primarySceneIsModel = false }
        let target = submission.texture
        let camera = submission.camera
        lastTransparencySortCPU = 0
        if metrics.mode != .off, submission.missedRequests > 0 { runtime.missed(submission.missedRequests) }
        guard !stopped, let slot = freeSlots.popLast() else {
            if !stopped { deferSceneFrame(submission) }
            completion?(0, "Renderer unavailable")
            return nil
        }
        let start = metrics.mode == .off ? nil : CACurrentMediaTime()
        let cpuStart = start.map { _ in clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
        if let error = prepareInteractionGeometry(submission) {
            freeSlots.append(slot)
            completion?(0, error)
            return nil
        }
        do {
            try volumes.prepare(submission.volumeOverlay)
        } catch {
            freeSlots.append(slot)
            completion?(0, error.localizedDescription)
            return nil
        }
        let width = target.width
        let height = target.height
        let context = Self.frameContext(for: submission, width: width, height: height)
        var sample = RuntimeFrame(at: start ?? 0, context: context)
        sample.presentationID = submission.presentationID
        sample.camera = camera.position
        sample.cameraForward = camera.forward
        sample.requestInterval = submission.requestInterval
        sample[.input] = submission.viewportStages.x
        sample[.simulation] = submission.viewportStages.y
        sample[.gizmo] = submission.viewportStages.z
        sample[.hover] = submission.viewportStages.w
        if let start, let requested = submission.requestedAt { sample[.queue] = (start - requested) * 1000 }
        var stageStart = start ?? 0
        func stage(_ name: FrameStage, _ sample: inout RuntimeFrame) {
            guard start != nil else { return }
            let now = CACurrentMediaTime()
            sample[name] += (now - stageStart) * 1000
            stageStart = now
        }
        viewportPixels = [width, height]
        if depth?.width != width || depth?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = [.renderTarget, .shaderRead]
            depth = device.makeTexture(descriptor: descriptor)
        }
        guard let depth, let command = queue.makeCommandBuffer() else {
            freeSlots.append(slot)
            completion?(0, "Unable to allocate frame")
            return nil
        }
        let daylight = submission.view.dayTime.map(DaylightPreview.init)
        var frame = sceneCamera(for: submission, slot: slot, daylight: daylight)
        stage(.prepare, &sample)
        if let installedIsolationRevision, let revision = submission.isolatedTerrainRevision, revision > installedIsolationRevision {
            self.installedIsolationRevision = revision
            retireCommittedPreview()
        }
        let previewRetired =
            submission.previewAcceptedRevision.map { accepted in
                if let terrain = submission.isolatedTerrainRevision { return terrain >= accepted }
                return installedIsolationRevision == nil && accepted <= previewHandoffs.latestRevision && committedPreview?.revision != accepted
            } ?? false
        let currentPreview = previewRetired ? nil : submission.preview
        let pending =
            submission.showsPendingEdits
                && (currentPreview == nil || submission.previewKind == .hover || installedIsolationRevision != nil && submission.previewKind == .brush)
            ? committedPreview : nil
        let preview = pending?.preview ?? currentPreview
        let acceptedRevision = pending?.revision ?? (currentPreview == nil ? nil : submission.previewAcceptedRevision)
        if pending != nil {
            submission.previewRotation = nil
            submission.previewTranslation = .zero
            if submission.previewKind == .hover { submission.stampBounds = [] }
        }
        frame.acceptedPreview = acceptedRevision == nil ? 0 : 1
        if metrics.mode == .profile {
            sample.requestedDocumentRevision = submission.requestedDocumentRevision
            sample.installedDocumentRevision = installedRevision.values.max()
            sample.pendingTerrainColumns = requiredRevision.reduce(0) {
                $0 + (retained.contains($1.key) && installedRevision[$1.key, default: 0] < $1.value ? 1 : 0)
            }
            if currentPreview != nil, pending == nil {
                sample.previewGeneration = submission.previewGeneration
                sample.previewHasPreparedEdit = submission.previewHasPreparedEdit
            }
            sample.acceptedPreviewRevision = acceptedRevision
        }
        maskEntities(preview?.entities ?? [])
        let sceneGeometry = submission.isolation == nil ? geometry : submission.isolatedTerrain?.geometry ?? [:]
        let ordered = prepareSceneGeometry(for: submission, in: sceneGeometry, slot: slot, sample: &sample)
        stage(.cull, &sample)
        withUnsafeBytes(of: &frame) { uniforms[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        updateAnimation(animationBuffers[slot], at: start ?? CACurrentMediaTime(), enabled: submission.view.animatedTextures)
        let pass = Self.scenePass(for: submission, depth: depth, frame: frame, daylight: daylight)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            freeSlots.append(slot)
            completion?(0, "Unable to encode frame")
            return nil
        }
        encoder.setCullMode(.none)
        bindSceneEncoder(encoder, submission: submission, slot: slot)
        atmosphere.bind(encoder, slot: slot)
        stage(.prepare, &sample)
        encoder.pushDebugGroup("Sky")
        atmosphere.drawSky(encoder, slot: slot, depthRead: depthRead, depthWrite: depthWrite)
        encoder.popDebugGroup()
        stage(.sky, &sample)
        let drawing = prepareGeometryDrawing(for: submission, frame: frame, preview: preview, columns: ordered, slot: slot)
        drawGeometry(submission, drawing: drawing, encoder: encoder, sample: &sample, stage: stage)
        encoder.setVertexBuffer(uniforms[slot], offset: 0, index: 1)
        atmosphere.bind(encoder, slot: slot)
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        encoder.pushDebugGroup("Clouds")
        atmosphere.drawClouds(encoder, depthRead: depthRead, depthWrite: depthWrite)
        encoder.popDebugGroup()
        sample.cloudCells = atmosphere.cloudCellCount
        stage(.clouds, &sample)
        encoder.pushDebugGroup("Weather")
        sample.weatherColumns = drawWeather(camera, geometry: sceneGeometry, encoder: encoder)
        encoder.popDebugGroup()
        stage(.weather, &sample)
        sample.effectEmitters = drawEffectPreviews(
            submission, preview: preview, visible: ordered, encoder: encoder, slot: slot)
        stage(.effects, &sample)
        encoder.endEncoding()
        do {
            if let overlay = submission.volumeOverlay {
                let drawn = try volumes.draw(
                    overlay, command: command, target: target, sceneDepth: depth, camera: camera,
                    uniforms: uniforms[slot], visibleArea: submission.visibleArea)
                sample.drawCalls += drawn.calls
                sample.quads += drawn.quads
            }
            try drawSceneGuides(
                submission, command: command, drawing: drawing, acceptedRevision: acceptedRevision, previewInstalled: previewRetired && pending == nil,
                sample: &sample)
        } catch {
            freeSlots.append(slot)
            completion?(0, error.localizedDescription)
            return nil
        }
        stage(.overlays, &sample)
        let capture = encodeCapture(target, command: command, hasTerrain: !ordered.isEmpty)
        if let cpuStart { sample.encodingCPU = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1_000_000 }
        sample.transparencySortCPU = lastTransparencySortCPU
        stage(.submit, &sample)
        submitFrame(
            submission, command: command, slot: slot, capture: capture, hasTerrain: !ordered.isEmpty, sample: &sample, start: start, completion: completion)
        return sample.effectEmitters > 0
    }

    private func drawSelectionBounds(
        _ submission: borrowing DrawableFrame, encoder: any MTLRenderCommandEncoder, hasPreview: Bool, acceptedRevision: UInt64?
    ) {
        let camera = submission.camera
        let auras = submission.auras
        func drawOutline(_ box: SelectionUniforms) {
            encoder.setRenderPipelineState(outlinePipeline)
            for (color, width) in [(SIMD4<Float>(0.02, 0.025, 0.02, box.color.w), Float(5)), (box.color, Float(3))] {
                var box = box
                var width = width
                box.color = color
                encoder.setVertexBytes(&box, length: MemoryLayout<SelectionUniforms>.stride, index: 0)
                encoder.setVertexBytes(&width, length: MemoryLayout<Float>.size, index: 4)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 72)
            }
        }

        if let overlay = submission.selection, overlay.showsBounds, !(overlay.box != nil && auras.contains(where: \.selected)) {
            var box = SelectionUniforms(overlay, camera: camera.position)
            encoder.setRenderPipelineState(selectionPipeline)
            if overlay.box != nil || overlay.preview && !hasPreview {
                if overlay.box != nil { box.color.w = 0.12 }
                box.filled = 1
                encoder.setVertexBytes(&box, length: MemoryLayout<SelectionUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
            }
            box.filled = 0
            box.color.w = 1
            drawOutline(box)
        }
        let chosen = submission.selection.flatMap { $0.showsBounds ? $0.outline : nil }
        let outlines = [
            (submission.bounds.map { OutlineBox($0) }, SIMD4<Float>(0.3, 0.62, 0.95, 1)),
            (submission.pending.map { OutlineBox($0) }, SIMD4<Float>(1, 0.85, 0.12, 0.6)),
            (submission.hover, SIMD4<Float>(1, 1, 1, 0.9)),
        ]
        for case (let box?, let color) in outlines where box != chosen {
            drawOutline(SelectionUniforms(box: box, camera: camera.position, color: color))
        }
        if submission.showsPendingEdits {
            let tones: [(PreviewHandoffs.Tone, SIMD4<Float>)] = [
                (.change, SIMD4(0.1, 0.8, 1, 0.8)), (.removal, SIMD4(1, 0.2, 0.15, 0.8)), (.mixed, SIMD4(0.9, 0.9, 0.9, 0.8)),
            ]
            for (tone, color) in tones {
                for bounds in previewHandoffs.bounds(excluding: acceptedRevision, tone: tone) {
                    drawOutline(SelectionUniforms(box: OutlineBox(bounds), camera: camera.position, color: color))
                }
            }
        }
        for bounds in submission.stampBounds.prefix(64) {
            drawOutline(SelectionUniforms(box: OutlineBox(bounds), camera: camera.position, color: SIMD4(1, 0.85, 0.12, 0.9)))
        }
        for bounds in submission.trimmedBounds.prefix(6) {
            var box = SelectionUniforms(box: OutlineBox(bounds), camera: camera.position, color: SIMD4(1, 0.15, 0.12, 0.07))
            box.filled = 1
            encoder.setRenderPipelineState(selectionPipeline)
            encoder.setVertexBytes(&box, length: MemoryLayout<SelectionUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
            box.filled = 0
            box.color.w = 0.75
            box.dashed = 1
            encoder.setVertexBytes(&box, length: MemoryLayout<SelectionUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 24)
        }
    }

    private func drawInteractionOutlines(
        _ submission: borrowing DrawableFrame, encoder: any MTLRenderCommandEncoder, slot: Int
    ) {
        let camera = submission.camera
        func drawRibbon(tint: SIMD4<Float>, width: Float, draw: () -> Void) {
            for (color, thickness) in [(SIMD4<Float>(0.02, 0.025, 0.02, 1), width + 2), (tint, width)] {
                var color = color
                var thickness = thickness
                encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setVertexBytes(&thickness, length: MemoryLayout<Float>.size, index: 4)
                draw()
            }
        }
        if let markers = submission.entityStroke, let geometry = entityStrokeGeometry, geometry.id == markers.id, geometry.count == markers.count {
            encoder.setRenderPipelineState(entityStrokePipeline)
            encoder.setVertexBuffer(geometry.buffer, offset: 0, index: 0)
            var origin = SIMD4(SIMD3<Float>(markers.origin.vector - camera.position), 0)
            var segments: UInt32 = 24
            encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.setVertexBytes(&segments, length: MemoryLayout<UInt32>.stride, index: 5)
            drawRibbon(tint: SIMD4(1, 0.85, 0.12, 1), width: 2) {
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: Int(segments) * 3 * 6, instanceCount: geometry.count)
            }
        }
        func drawEdges(buffer: any MTLBuffer, offset: Int = 0, count: Int, position: SIMD3<Double>, tint: SIMD4<Float>, width: Float = 2) {
            encoder.setRenderPipelineState(brushOutlinePipeline)
            encoder.setVertexBuffer(buffer, offset: offset, index: 0)
            var origin = SIMD4(SIMD3<Float>(position - camera.position), 0)
            encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            drawRibbon(tint: tint, width: width) {
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count * 3)
            }
        }
        if let outline = submission.strokeOutline, let geometry = strokeGeometry, geometry.id == outline.id {
            let tint: SIMD4<Float> = outline.erase ? SIMD4(1, 0.25, 0.18, 1) : SIMD4(0.1, 0.8, 1, 1)
            drawEdges(buffer: geometry.buffer, count: geometry.count, position: outline.origin.vector, tint: tint)
        }
        if let brush = submission.brush {
            if case .forecast(let outline)? = brush.terrain, let geometry = terrainHoverGeometry.value, geometry.id == outline.id {
                if geometry.raised > 0 {
                    drawEdges(
                        buffer: geometry.buffer, count: geometry.raised, position: outline.origin.vector, tint: SIMD4(0.1, 0.8, 1, 1))
                }
                if geometry.lowered > 0 {
                    drawEdges(
                        buffer: geometry.buffer, offset: geometry.loweredOffset, count: geometry.lowered, position: outline.origin.vector,
                        tint: SIMD4(1, 0.25, 0.18, 1))
                }
            } else if let geometry = brushGeometry, geometry.settings == brush.settings {
                drawEdges(
                    buffer: geometry.buffer, count: geometry.count, position: brush.center.vector,
                    tint: brush.erase ? SIMD4(1, 0.25, 0.18, 1) : SIMD4(0.1, 0.8, 1, 1))
            }
        }
    }

    private func drawBuildPlane(_ submission: borrowing DrawableFrame, encoder: any MTLRenderCommandEncoder) {
        guard let guides = submission.guides, let bounds = guides.buildPlane else { return }
        let camera = submission.camera
        let lower = SIMD3<Float>(bounds.lower.vector - camera.position)
        let upper = SIMD3<Float>(bounds.upper.vector + 1 - camera.position)
        let plane = (
            SIMD4(lower.x, Float(Double(guides.planeY ?? bounds.lower.y) - camera.position.y), lower.z, 0),
            SIMD4(upper, 0), SIMD4(Float(-camera.position.x), Float(-camera.position.z), 0, 0)
        )
        encoder.setRenderPipelineState(buildGridPipeline)
        encoder.setDepthStencilState(blendDepthRead)
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        encoder.setCullMode(.none)
        withUnsafeBytes(of: plane) { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 8) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    private func drawGuideLines(_ submission: borrowing DrawableFrame, encoder: any MTLRenderCommandEncoder, slot: Int) {
        guard let points = submission.guides?.vertices(camera: submission.camera.position) else { return }
        if !points.isEmpty, points.count * MemoryLayout<SIMD4<Float>>.stride <= guideBuffers[slot].length {
            points.withUnsafeBytes { guideBuffers[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            encoder.setRenderPipelineState(guidePipeline)
            encoder.setVertexBuffer(guideBuffers[slot], offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: points.count)
        }
    }

    private func presented(at time: Double, terrain: Bool, inputAt: Double?, context: FrameContext, presentationID: UUID?, frameID: UInt64?) {
        metrics.presented(at: time, terrain: terrain, inputAt: inputAt)
        runtime.presented(at: time, context: context, presentationID: presentationID, frameID: frameID)
    }
    package func recordedFrames(since time: Double) -> [RuntimeFrame] { runtime.recordedFrames(since: time) }
    package func liveMetrics(at time: Double = CACurrentMediaTime()) async -> [RuntimeProfile] {
        let snapshot = runtime
        let model = primarySceneIsModel
        return (try? await diagnostics.run { snapshot.profiles(at: time).filter { $0.context.primary != false && ($0.context.scene == "Model") == model } })
            ?? []
    }
    private func completed(slot: Int, gpuStart: Double, gpuEnd: Double, callbackAt: Double, capture: FrameCapture?, error: String?, frameID: UInt64?) async {
        let gpu = gpuEnd - gpuStart
        if let frameID {
            runtime.completed(frameID: frameID, gpuStartedAt: gpuStart, gpuFinishedAt: gpuEnd, callbackAt: callbackAt, recordedAt: CACurrentMediaTime())
        }
        freeSlots.append(slot)
        if !sceneSlotWaiters.isEmpty || !sceneRedraws.isEmpty { notifySceneSlotAvailable() }
        if metrics.mode != .off, gpu > 0 { metrics.gpu.append(gpu * 1000) }
        if let error { captureError = error }
        if let capture {
            do { try await captureWriter.run { try capture.save() } } catch { captureError = error.localizedDescription }
            captureInFlight = false
        }
        resumeFinishWaiters()
    }

    package func report() async -> Data {
        var report = RendererReport(
            metrics: metrics, documentRevision: installedRevision.values.max() ?? 0,
            pendingReplacements: geometry.keys.filter { installedRevision[$0, default: 0] < requiredRevision[$0, default: 0] }.count,
            objectAtlasBytes: objectTexture.allocatedSize, objectQuads: geometry.values.reduce(0) { $0 + ($1.objects?.count ?? 0) },
            modelBytes: models.length, geometryBytes: bytes, residentColumns: geometry.count, physicalMemory: ProcessInfo.processInfo.physicalMemory,
            workingSet: device.recommendedMaxWorkingSetSize, viewport: viewportPixels, inFlight: uniforms.count - freeSlots.count,
            capturePending: captureInFlight || captureURL != nil, device: device.name, error: captureError)
        report.indexBytes = quadIndices.length
        let snapshot = report
        let frames = runtime
        let time = CACurrentMediaTime()
        return
            (try? await diagnostics.run {
                var report = snapshot
                report.runtime = frames.profiles(at: time)
                report.hitches = frames.recentHitches(at: time)
                return try report.encode()
            }) ?? Data()
    }
}
