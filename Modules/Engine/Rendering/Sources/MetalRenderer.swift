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
    package let hasAnimatedEntities: Bool
}

package struct AnimatedSceneEntity: Sendable {
    package let key: Data
    package let terrain: IsolatedTerrain
    package init(key: Data, terrain: IsolatedTerrain) {
        self.key = key
        self.terrain = terrain
    }
}

package struct DrawableFrame: @unchecked Sendable {
    package let texture: any MTLTexture
    package var drawable: (any CAMetalDrawable)? = nil
    package let camera: CameraSnapshot
    package var selection: SelectionOverlay? = nil
    package var preview: RenderPreview? = nil
    package var requestedDocumentRevision: UInt64?
    package var previewGeneration: UInt64?
    package var previewHasPreparedEdit = false
    package var previewRotation: PreviewRotation? = nil
    package var bounds: BlockSelection? = nil
    package var isolation: BlockSelection?
    package var isolatedTerrain: IsolatedTerrain?
    package var isolatesSceneObjects = false
    package var visibleEntityKeys: Set<Data>?
    package var hover: OutlineBox? = nil
    package var brush: BrushCursor? = nil
    package var strokeOutline: BrushStrokeOutline? = nil
    package var volumeOverlay: VolumeOverlay? = nil
    package var volumeSection: VolumeSection? = nil
    package var volumeContours = false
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
    package var animatedEntities = false
    package var animatedEntity: AnimatedSceneEntity?
    package var entityTime: Double?
    package var entityClip: EntityAnimationID = .idle
    package var entityClipTime: Double?
    package var hurtProgress: Float?
    package var hurtEntityKey: Data?
    package var visibleArea: SIMD4<Int>?
    package var requestedAt: Double?
    package var callbackAt: Double?
    package var requestInterval: Double?
    package var displayDeadline: Double?
    package var targetPresentationAt: Double?
    package var viewportStages = SIMD4<Double>(repeating: 0)
    package var referenceTerrain = false
    package var presentationState = "Offscreen"
    package var presentationActivity: String?
    package var targetFPS: Float?
    package var presentationID: UUID?
    package var presentationIsPrimary = true
    package var encoded: (@Sendable () -> Void)?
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
    package var animatedEntities: Bool
    package var time: Double? = nil
    package var entityTime: Double? = nil
    package var entityClip: EntityAnimationID = .idle
    package var entityClipTime: Double? = nil
    package var hurtProgress: Float? = nil
    package var requestedAt: Double?
    package var presentationState = "Offscreen"
    package var presentationActivity: String?
    package var targetFPS: Float?
    package var presentationID: UUID?
    package var presentationIsPrimary = true
    package var transparentBackground = false
    package init(
        texture: any MTLTexture, drawable: (any CAMetalDrawable)? = nil, eye: SIMD3<Float>, center: SIMD3<Float>, aspect: Float, animatedTextures: Bool = true,
        animatedEntities: Bool = false, time: Double? = nil, entityTime: Double? = nil, hurtProgress: Float? = nil, transparentBackground: Bool = false,
        entityClip: EntityAnimationID = .idle, entityClipTime: Double? = nil
    ) {
        self.texture = texture
        self.drawable = drawable
        self.eye = eye
        self.center = center
        self.aspect = aspect
        self.animatedTextures = animatedTextures
        self.animatedEntities = animatedEntities
        self.time = time
        self.entityTime = entityTime
        self.entityClip = entityClip
        self.entityClipTime = entityClipTime
        self.hurtProgress = hurtProgress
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
        let opaque: (buffer: any MTLBuffer, count: Int)?
        let translucent: (buffer: any MTLBuffer, count: Int)?
        let overlays: (buffer: any MTLBuffer, count: Int)?
        let objects: (buffer: any MTLBuffer, count: Int)?
        let terrainOrder: BlendOrder?
        let objectOrder: BlendOrder?
        let opaqueObjectRanges: [Range<Int>]
        let motions: EntityMotionBuffers?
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
    private let auraBuffers: [any MTLBuffer]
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
    private var previewHandoffs = PreviewHandoffs()
    private nonisolated let editorScene = EditorSceneResources()
    private let modelOwner = UUID()
    private let allocateModelBuffer: @Sendable ([PreviewVertex]) -> (any MTLBuffer)?
    private var modelDepth: [SIMD2<Int>: any MTLTexture] = [:]
    private var modelDepthOrder: [SIMD2<Int>] = []
    package private(set) var modelDepthAllocations = 0
    private var modelInFlight = 0
    private var freeModelSlots = Array(0..<RenderingResources.modelFrameSlots)
    private let modelAnimationBuffers: [any MTLBuffer]
    private let selectionDepth: any MTLDepthStencilState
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
    private var geometryRevision: UInt64 = 0
    package private(set) var hasVisibleEffects = false
    private var drawOrder = TerrainDrawOrder()
    private var demandRevision: UInt64 = 0
    private var requiredRevision: [ColumnAddress: UInt64] = [:]
    private var installedRevision: [ColumnAddress: UInt64] = [:]
    private var retained = Set<ColumnAddress>()
    private var freeSlots = Array(0..<Int(RenderFrameSlots))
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
        materialStore: RenderMaterialStore? = nil,
        modelAllocator: (@Sendable ([PreviewVertex]) -> (any MTLBuffer)?)? = nil,
        geometryAllocator: (@Sendable (UnsafeRawBufferPointer) -> (any MTLBuffer)?)? = nil
    ) throws {
        self.device = device
        self.byteLimit = byteLimit
        allocateModelBuffer =
            modelAllocator ?? { vertices in
                vertices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            }
        allocateGeometryBuffer = geometryAllocator ?? { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        guard let queue = device.makeCommandQueue(), let library = try? device.makeDefaultLibrary(bundle: RenderingResources.bundle) else {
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
        selectionDescriptor.depthAttachmentPixelFormat = .depth32Float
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
        selectionDescriptor.vertexFunction = library.makeFunction(name: "buildGridVertex")
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "buildGridFragment")
        buildGridPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "selectionFragment")
        auraBuffers = try (0..<Int(RenderFrameSlots)).map { _ in
            guard let buffer = device.makeBuffer(length: 512 << 10, options: .storageModeShared) else {
                throw WorldError.invalid("Metal entity highlight allocation failed")
            }
            return buffer
        }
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
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "modelFragment")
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
        let overlayDepth = MTLDepthStencilDescriptor()
        overlayDepth.depthCompareFunction = .always
        overlayDepth.isDepthWriteEnabled = false
        guard let selectionDepth = device.makeDepthStencilState(descriptor: overlayDepth) else {
            throw WorldError.invalid("Metal selection depth allocation failed")
        }
        self.selectionDepth = selectionDepth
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

    package func install(_ packets: [TerrainPacket], documentRevision: UInt64) async throws -> UInt64? {
        guard !stopped else { return nil }
        guard packets.allSatisfy({ $0.motions.allSatisfy { $0.billboard != nil && $0.joints.isEmpty } }) else {
            throw WorldError.invalid("Preview motion cannot be installed as terrain geometry")
        }
        await beginResourcePreparation()
        defer { endResourcePreparation() }
        guard !stopped else { return nil }
        try Task.checkCancellation()
        let visible = packets.filter { retained.contains($0.address) }
        guard
            visible.allSatisfy({ documentRevision >= requiredRevision[$0.address, default: 0] && documentRevision >= installedRevision[$0.address, default: 0] }
            )
        else { return nil }
        let added = visible.reduce(0) { $0 + geometryBytes($1) }
        let replaced = visible.reduce(0) { $0 + (geometry[$1.address]?.bytes ?? 0) }
        guard bytes - replaced + added + (sceneObjects?.bytes ?? 0) <= byteLimit else {
            throw WorldError.invalid("Terrain replacement exceeds the rendering memory budget")
        }
        guard !visible.isEmpty else { return demandRevision }
        var replacements = try await prepareResources { [self] check in
            var result: [ColumnAddress: Geometry] = [:]
            for packet in visible {
                try check()
                result[packet.address] = try upload(packet, check: check)
            }
            return result
        }
        guard !stopped else { return nil }
        try Task.checkCancellation()
        replacements = replacements.filter { retained.contains($0.key) }
        guard replacements.keys.allSatisfy({ documentRevision >= requiredRevision[$0, default: 0] && documentRevision >= installedRevision[$0, default: 0] })
        else { return nil }
        let replacementBytes = replacements.reduce(0) { $0 + $1.value.bytes - (geometry[$1.key]?.bytes ?? 0) }
        guard bytes + replacementBytes + (sceneObjects?.bytes ?? 0) <= byteLimit else {
            throw WorldError.invalid("Terrain replacement exceeds the rendering memory budget")
        }
        for (address, var replacement) in replacements {
            replacement.previewObjectRanges = EntityMeshRange.visible(
                replacement.entityRanges, count: replacement.objects?.count ?? 0, excluding: maskedEntities)
            bytes += replacement.bytes - (geometry[address]?.bytes ?? 0)
            geometry[address] = replacement
            installedRevision[address] = documentRevision
        }
        if !replacements.isEmpty { geometryRevision &+= 1 }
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
        return IsolatedTerrain(geometry: ready, byteCount: actualSize, hasAnimatedEntities: packets.contains { !$0.motions.isEmpty })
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
            + EntityMotionBuffers.gpuBytes(packet.motions, slots: RenderingResources.frameSlots, device: device)
    }

    private nonisolated func objectBlend(
        _ quads: [ObjectQuad], buffer: any MTLBuffer, motions: [EntityPartMotion] = [], check: @Sendable () throws -> Void = {}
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
            centers.append(SIMD4(mean.x, mean.y, mean.z, Float(bitPattern: UInt32(quad.surfaceLayer) | UInt32(quad.motionIndex) << 8)))
            sources.append(UInt32(index))
            if first < index { opaque.append(first..<index) }
            first = index + 1
        }
        if first < quads.count { opaque.append(first..<quads.count) }
        let order = try BlendOrder.prepare(
            centers: centers, sources: sources, geometry: buffer, stride: MemoryLayout<ObjectQuad>.stride,
            slots: RenderingResources.frameSlots, device: device, motions: motions, partitioned: true, check: check)
        return (order, opaque)
    }

    private nonisolated func upload(_ packet: TerrainPacket, check: @Sendable () throws -> Void = {}) throws -> Geometry {
        guard packet.effects.count <= EntityEffect.columnLimit, packet.effects.allSatisfy(\.valid) else { throw WorldError.invalid("Invalid effect previews") }
        guard packet.motions.count <= Int(RenderMotionLimit), packet.motions.allSatisfy(\.valid),
            packet.objects.allSatisfy({ Int($0.motionIndex) <= packet.motions.count })
        else { throw WorldError.invalid("Invalid isolated entity motion") }
        let margin = packet.objects.reduce(modelMargin) { margin, quad in
            let bounds = EntityDisplay.bounds(quad, motions: packet.motions)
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
        let objectSort = try objects.map { try objectBlend(packet.objects, buffer: $0.buffer, motions: packet.motions, check: check) }
        let opaqueRanges = objectSort?.opaque ?? []
        let motions = try EntityMotionBuffers.prepare(packet.motions, slots: RenderingResources.frameSlots, device: device)
        let size =
            packet.byteCount + (terrainOrder?.byteCount ?? 0) + (objectSort?.order?.byteCount ?? 0) + opaqueRanges.capacity * MemoryLayout<Range<Int>>.stride
            + (motions?.gpuBytes ?? 0)
        return try Geometry(
            opaque: geometryBuffer(packet.opaque), translucent: translucent, overlays: geometryBuffer(packet.overlays),
            objects: objects, terrainOrder: terrainOrder, objectOrder: objectSort?.order, opaqueObjectRanges: opaqueRanges,
            motions: motions, entityRanges: packet.entityRanges, previewObjectRanges: nil,
            margin: max(margin, packet.effects.isEmpty ? 0 : 16), missingSavedLight: packet.missingSavedLight, bytes: size, minimumY: packet.minimumY,
            maximumY: packet.maximumY, weather: geometryBuffer(packet.weather), effects: packet.effects)
    }

    package func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) -> Set<ColumnAddress> {
        guard revision >= demandRevision else { return Set(geometry.keys) }
        demandRevision = revision
        retained = addresses
        for address in Array(geometry.keys) where !addresses.contains(address) {
            bytes -= geometry.removeValue(forKey: address)!.bytes
            installedRevision[address] = nil
            geometryRevision &+= 1
        }
        retireCommittedPreview()
        return Set(geometry.keys.filter { installedRevision[$0, default: 0] >= requiredRevision[$0, default: 0] })
    }

    package func capture(to path: URL) {
        guard !stopped else { return }
        captureURL = path
    }

    package func finish() async {
        stopped = true
        if captureURL != nil {
            captureError = "Requested frame capture was not submitted"
            captureURL = nil
        }
        if freeSlots.count < uniforms.count || captureInFlight || modelInFlight > 0 || preparingResources > 0 {
            await withCheckedContinuation { finishWaiters.append($0) }
        }
        strokeGeometry = nil
        entityStrokeGeometry = nil
        volumes.reset()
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
        let animationFlags = model.motions != nil ? RenderEntityAnimation : 0
        if animationFlags != 0 {
            model.motions?.sample(
                slot: slot, at: frame.entityTime ?? time, enabled: frame.animatedEntities,
                clip: frame.entityClip, clipTime: frame.entityClipTime, forward: forward)
        }
        var camera = CameraFrame(
            right: SIMD4(right, 0), up: SIMD4(up, 0), forward: SIMD4(forward, 0), projection: SIMD4(sy / max(0.01, frame.aspect), sy, 0.05, 0),
            flags: animationFlags)
        camera.viewport = SIMD4(Float(frame.texture.width), Float(frame.texture.height), 0, 0)
        let reaction = ModelReaction(progress: frame.hurtProgress)
        camera.modelReaction = SIMD4(0, reaction.flash, 0, 0)
        camera.modelPivot = SIMD4(frame.center, 0)
        var origin = SIMD4(-frame.eye, 0)
        encoder.setCullMode(.none)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setFragmentBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        bindEntityMotion(model.motions, slot: slot, encoder: encoder)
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
                        transforms: animationFlags != 0 ? model.motions?.transforms(slot: slot) : nil)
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
        guard geometry.motions.count <= Int(RenderMotionLimit), geometry.motions.allSatisfy({ $0.billboard != nil && $0.joints.isEmpty && $0.valid }) else {
            throw WorldError.invalid("Invalid display preview transforms")
        }
        let mask = try PreviewCellMask(geometry.replacedBlocks, origin: geometry.origin, source: geometry.sourceMask, check: check)
        let faceSize = Int(RenderPreviewVertexCount)
        guard geometry.vertices.count % faceSize == 0 else { throw WorldError.invalid("Invalid preview faces") }
        var vertices: [PreviewVertex] = []
        var blended: [PreviewVertex] = []
        var overlays: [PreviewVertex] = []
        for start in stride(from: 0, to: geometry.vertices.count, by: faceSize) {
            if start & 4095 == 0 { try check() }
            let vertex = geometry.vertices[start]
            guard let flags = UInt32(exactly: vertex.position.w), let reference = UInt32(exactly: vertex.texture.w),
                flags <= RenderPreviewIntegerLimit, reference <= RenderPreviewIntegerLimit,
                Int(RenderPreviewMotion(reference)) <= geometry.motions.count,
                RenderPreviewInterpolatesLight(flags) == 0 || RenderPreviewHasLight(flags) != 0
            else { throw WorldError.invalid("Invalid preview material") }
            let face = geometry.vertices[start..<start + faceSize]
            for vertex in face.dropFirst() {
                guard UInt32(exactly: vertex.position.w) == flags, let current = UInt32(exactly: vertex.texture.w),
                    current <= RenderPreviewIntegerLimit, RenderPreviewMetadata(current) == RenderPreviewMetadata(reference),
                    RenderPreviewMotion(current) == RenderPreviewMotion(reference)
                else { throw WorldError.invalid("Inconsistent preview face metadata") }
            }
            if RenderPreviewMetadata(reference) & RenderPreviewOverlay != 0 {
                overlays.append(contentsOf: face)
            } else if flags & RenderSurfaceBlend != 0 && RenderPreviewMode(reference) != RenderPreviewRemoved {
                blended.append(contentsOf: face)
            } else {
                vertices.append(contentsOf: face)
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
            mask: (maskBuffer, UInt32(mask.slots.count), mask.origin), effects: geometry.effects, remeshColumns: geometry.remeshColumns,
            sourceMaskOrigin: mask.sourceOrigin, sourceMaskedColumns: Set(geometry.sourceMask?.blocks.map(\.column) ?? []))
        try check()
        result.translucent = try geometryBuffer(blended)
        try check()
        result.motions = try EntityMotionBuffers.prepare(geometry.motions, slots: RenderingResources.frameSlots, device: device)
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
                blended, buffer: translucent.buffer, slots: RenderingResources.frameSlots, device: device, motions: geometry.motions, partitioned: true,
                check: check)
        }
        return result
    }

    package func commitPreview(_ preview: RenderPreview, revision: UInt64, addresses: Set<ColumnAddress>, erasing: Bool = false) {
        guard !stopped,
            previewHandoffs.append(
                preview.bounds, revision: revision, addresses: addresses.union(preview.remeshColumns), retained: retained, installed: installedRevision,
                tone: erasing ? .removal : .change)
        else { return }
        committedPreview = (preview, revision, addresses.union(preview.remeshColumns))
        retireCommittedPreview()
    }

    package func commitPreviewBounds(_ bounds: [BlockSelection], revision: UInt64, addresses: Set<ColumnAddress>, erasing: Bool = false) {
        guard !stopped,
            previewHandoffs.append(
                bounds, revision: revision, addresses: addresses, retained: retained, installed: installedRevision, tone: erasing ? .removal : .change)
        else {
            return
        }
        committedPreview = nil
        retireCommittedPreview()
    }

    private func retireCommittedPreview() {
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

    package func prepareBrush(_ settings: BrushSettings) async {
        guard requestedBrush != settings else { return }
        requestedBrush = settings
        guard let lines = try? await brushWork.run({ BrushFootprint.lines(settings) }), !lines.isEmpty, requestedBrush == settings else { return }
        let buffer = lines.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        if let buffer { brushGeometry = (settings, buffer, lines.count) }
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
        if let isolation = submission.isolation {
            frame.modelPivot = SIMD4(SIMD3<Float>((isolation.lower.vector + isolation.upper.vector + 1) / 2 - camera.position), 0)
        }
        frame.viewport = SIMD4(Float(submission.texture.width), Float(submission.texture.height), 0, 0)
        if let bounds = submission.isolation, submission.isolatedTerrain == nil {
            let isolationBoundaryPadding: Float = 0.001
            frame.isolationLower = SIMD4(SIMD3<Float>(bounds.lower.vector - camera.position) - isolationBoundaryPadding, 0)
            frame.isolationEnabled = 1
            frame.isolationUpper = SIMD4(SIMD3<Float>(bounds.upper.vector + 1 - camera.position) + isolationBoundaryPadding, 0)
        }
        if let section = submission.volumeSection, (0..<3).contains(section.axis) {
            if frame.isolationEnabled == 0 {
                frame.isolationLower = SIMD4(repeating: -1e20)
                frame.isolationUpper = SIMD4(repeating: 1e20)
                frame.isolationEnabled = 1
            }
            let plane = Float(Double(section.position) - camera.position[section.axis])
            let sectionBoundaryPadding: Float = 0.0001
            if section.reversed {
                frame.isolationLower[section.axis] = max(frame.isolationLower[section.axis], plane - sectionBoundaryPadding)
            } else {
                frame.isolationUpper[section.axis] = min(frame.isolationUpper[section.axis], plane + sectionBoundaryPadding)
            }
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

    private typealias VisibleGeometry = (address: ColumnAddress, part: Geometry, animation: Bool)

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
            ? drawOrder.ordered(sceneGeometry.keys, at: camera.position, revision: geometryRevision)
            : sceneGeometry.keys.sorted { distance($0) < distance($1) }
        var ordered = addresses.compactMap { address -> (address: ColumnAddress, part: Geometry, animation: Bool)? in
            guard let part = sceneGeometry[address] else { return nil }
            guard part.bytes > 0, culling.intersects(address, minimumY: part.minimumY, maximumY: part.maximumY, margin: part.margin) else { return nil }
            return (address, part, false)
        }
        if submission.animatedEntities, let entity = submission.animatedEntity {
            for (address, part) in entity.terrain.geometry
            where culling.intersects(address, minimumY: part.minimumY, maximumY: part.maximumY, margin: part.margin) {
                ordered.append((address, part, true))
            }
        }
        return ordered
    }

    private func drawEffectPreviews(
        _ submission: borrowing DrawableFrame, preview: RenderPreview?,
        visible ordered: [VisibleGeometry], encoder: any MTLRenderCommandEncoder, slot: Int
    ) -> Int {
        let camera = submission.camera
        let effectTime = submission.effectTime
        let frameTime = submission.time
        let rotation = submission.previewRotation
        let visibleKeys = submission.visibleEntityKeys
        let animates = submission.animatedEntities
        let animatedKey = submission.animatedEntity?.key
        guard submission.view.effectPreviews != false else { return 0 }
        var active = Array((preview?.effects ?? []).prefix(EntityEffect.frameLimit))
        if let rotation { active = active.map { $0.translated(rotation.point($0.position) - $0.position) } }
        var seen = Set<Data>()
        for column in ordered where active.count < EntityEffect.frameLimit {
            for effect in column.part.effects where active.count < EntityEffect.frameLimit {
                guard preview?.entities.contains(effect.key) != true,
                    visibleKeys?.contains(effect.key) != false,
                    column.animation || !animates || animatedKey != effect.key,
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
        let hurtFrame: CameraFrame
        let hurtKey: Data?
        let previewCamera: CameraFrame
        let previewOrigin: SIMD4<Float>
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
        let hasSection = submission.volumeSection != nil
        let isIsolated = submission.isolation != nil
        let isolationReady = submission.isolatedTerrain != nil
        let supportsCompact = !referenceTerrain && !hasClip && !hasSecondClip && !hasSection && (!isIsolated || isolationReady)
        var hurtFrame = frame
        hurtFrame.modelReaction.y = ModelReaction(progress: submission.hurtProgress).flash
        let hurtKey = hurtFrame.modelReaction.y > 0 ? submission.hurtEntityKey : nil
        var previewCamera = frame
        previewCamera.isolationEnabled = 0
        previewCamera.modelReaction = .zero
        previewCamera.flags &= ~RenderEntityAnimation
        if let motions = preview?.motions {
            previewCamera.flags |= RenderEntityAnimation
            motions.sample(
                slot: slot, at: 0, enabled: false, forward: camera.forward,
                parentYaw: Float((submission.previewRotation?.radians ?? 0).truncatingRemainder(dividingBy: 2 * .pi)))
        }
        if let rotation = submission.previewRotation {
            let center = rotation.center - camera.position
            previewCamera.previewRotation = SIMD4(Float(center.x), Float(center.z), Float(cos(rotation.radians)), Float(sin(rotation.radians)))
        }
        let previewOrigin = SIMD4(SIMD3<Float>((preview?.origin ?? .zero).vector - camera.position), 0)
        return GeometryDrawing(
            frame: frame, hurtFrame: hurtFrame, hurtKey: hurtKey, previewCamera: previewCamera, previewOrigin: previewOrigin,
            maskOrigin: maskOrigin, supportsCompact: supportsCompact, slot: slot, preview: preview, columns: columns)
    }

    private func bindGeometry(_ drawing: borrowing GeometryDrawing, encoder: any MTLRenderCommandEncoder) {
        let slot = drawing.slot
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentTexture(portalSky, index: 5)
        encoder.setFragmentTexture(portalSurface, index: 6)
        encoder.setFragmentBuffer(animationBuffers[slot], offset: 0, index: 0)
        encoder.setFragmentTexture(blendMipTexture, index: 7)
        encoder.setFragmentTexture(texture, index: 1)
        bindEntityMotion(nil, slot: slot, encoder: encoder)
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

    private func bindEntityMotion(_ motion: EntityMotionBuffers?, slot: Int, encoder: any MTLRenderCommandEncoder) {
        let colors = motion?.colors?[slot]
        var hasColors: UInt32 = colors == nil ? 0 : 1
        encoder.setVertexBuffer(motion?.buffers[slot] ?? models, offset: 0, index: 3)
        encoder.setVertexBuffer(colors ?? models, offset: 0, index: 8)
        encoder.setVertexBytes(&hasColors, length: MemoryLayout<UInt32>.size, index: 9)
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

    private func drawObjects(
        _ buffer: any MTLBuffer, range: Range<Int>, hurt: Range<Int>?, hurtFrame: inout CameraFrame, slot: Int, encoder: any MTLRenderCommandEncoder
    ) -> Int {
        let stride = MemoryLayout<ObjectQuad>.stride
        guard let hurt else { return drawQuads(buffer, count: range.count, first: range.lowerBound, stride: stride, encoder: encoder) }
        let lower = max(range.lowerBound, hurt.lowerBound)
        let upper = min(range.upperBound, hurt.upperBound)
        guard lower < upper else { return drawQuads(buffer, count: range.count, first: range.lowerBound, stride: stride, encoder: encoder) }
        var calls = drawQuads(buffer, count: lower - range.lowerBound, first: range.lowerBound, stride: stride, encoder: encoder)
        encoder.setFragmentBytes(&hurtFrame, length: MemoryLayout<CameraFrame>.stride, index: 1)
        calls += drawQuads(buffer, count: upper - lower, first: lower, stride: stride, encoder: encoder)
        encoder.setFragmentBuffer(uniforms[slot], offset: 0, index: 1)
        return calls + drawQuads(buffer, count: range.upperBound - upper, first: upper, stride: stride, encoder: encoder)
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

    private func visibleRanges(_ geometry: Geometry, count: Int, animation: Bool, in submission: borrowing DrawableFrame, preview: RenderPreview?) -> [Range<
        Int
    >]? {
        var excluded = preview?.entities ?? []
        if submission.animatedEntities, !animation, let entity = submission.animatedEntity { excluded.insert(entity.key) }
        if let keys = submission.visibleEntityKeys {
            excluded.formUnion(geometry.entityRanges.filter { !keys.contains($0.key) }.map(\.key))
            return EntityMeshRange.visible(geometry.entityRanges, count: count, excluding: excluded)
        }
        let hasIsolatedGeometry = submission.isolatedTerrain != nil
        let hasAnimatedEntity = submission.animatedEntity != nil
        return hasIsolatedGeometry || hasAnimatedEntity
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
        var origin = drawing.previewOrigin
        encoder.setVertexBytes(&previewCamera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setFragmentBytes(&previewCamera, length: MemoryLayout<CameraFrame>.stride, index: 1)
        encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        bindEntityMotion(ready.motions, slot: slot, encoder: encoder)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentTexture(objectTexture, index: 1)
        encoder.setCullMode(.none)
        if let order, let part = ready.translucent {
            let range = range ?? 0..<order.count
            encoder.setRenderPipelineState(previewBlendPipeline)
            encoder.setDepthStencilState(blendDepthRead)
            encoder.setVertexBuffer(part.buffer, offset: 0, index: 0)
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
        var hurtFrame = drawing.hurtFrame
        let hurtKey = drawing.hurtKey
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
                bindEntityMotion(nil, slot: slot, encoder: encoder)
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
                bindEntityMotion(objects ? geometry.motions : nil, slot: slot, encoder: encoder)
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
                    let hurt = hurtKey.flatMap { key in geometry.entityRanges.first { $0.key == key }?.quads }
                    for range in visibleRanges(geometry, count: part.count, animation: column.animation, in: submission, preview: preview) ?? [0..<part.count] {
                        for segment in geometry.objectOrder == nil ? [range] : geometry.opaqueObjectRanges {
                            let lower = max(range.lowerBound, segment.lowerBound)
                            let upper = min(range.upperBound, segment.upperBound)
                            guard lower < upper else { continue }
                            sample.drawCalls += drawObjects(part.buffer, range: lower..<upper, hurt: hurt, hurtFrame: &hurtFrame, slot: slot, encoder: encoder)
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
        let hurtKey = drawing.hurtKey
        let previewOrigin = drawing.previewOrigin
        let previewCamera = drawing.previewCamera
        var blends: [BlendEntry] = []
        for column in ordered {
            let geometry = column.part
            guard let order = geometry.objectOrder else { continue }
            let origin = Self.columnOrigin(column.address, camera: camera)
            let ranges = visibleRanges(geometry, count: geometry.objects?.count ?? 0, animation: column.animation, in: submission, preview: preview)
            let quads = geometry.objects?.buffer.contents().assumingMemoryBound(to: ObjectQuad.self)
            let hurt = hurtKey.flatMap { key in geometry.entityRanges.first { $0.key == key }?.quads }
            if let sorted = order.ordered(
                slot: slot, origin: SIMD3(origin.x, origin.y, origin.z), camera: frame,
                visible: { index in
                    (showsCreatures || quads?[index].isCreature != true) && (ranges?.contains { $0.contains(index) } ?? true)
                }, hurt: hurt, transforms: frame.flags & RenderEntityAnimation != 0 ? geometry.motions?.transforms(slot: slot) : nil,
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
            slot: slot, origin: SIMD3(previewOrigin.x, previewOrigin.y, previewOrigin.z), camera: previewCamera,
            transforms: preview?.motions?.transforms(slot: slot),
            column: preview?.origin.column ?? .init(x: 0, z: 0), columns: blendColumns)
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
                reuse: !mixedColumns.contains(column.address), column: column.address)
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
        var hurtFrame = drawing.hurtFrame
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
                bindEntityMotion(objects ? geometry.motions : nil, slot: slot, encoder: encoder)
                var origin = Self.columnOrigin(blend.address, terrain: !objects, camera: camera)
                encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setFragmentBytes(&maskSize, length: MemoryLayout<UInt32>.size, index: 3)
                var maskOffset = SIMD4<Float>(Float(blend.address.x * 16 - maskOrigin.x), Float(-maskOrigin.y), Float(blend.address.z * 16 - maskOrigin.z), 0)
                encoder.setVertexBytes(&maskOffset, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
            } else if let actor = sceneObjects, blend.source == .sceneObjects {
                encoder.setVertexBuffer(uniforms[slot], offset: 0, index: 1)
                buffer = actor.buffer
                encoder.setRenderPipelineState(compactObjects ? compactObjectBlendPipeline : objectBlendPipeline)
                bindEntityMotion(nil, slot: slot, encoder: encoder)
                var origin = SIMD4(SIMD3<Float>(actor.origin.vector - camera.position), 0)
                var maskOffset = SIMD4<Float>.zero
                var emptyMaskSize: UInt32 = 0
                encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setFragmentBytes(&emptyMaskSize, length: MemoryLayout<UInt32>.size, index: 3)
                encoder.setVertexBytes(&maskOffset, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
            } else {
                continue
            }
            for run in blend.order.runs {
                let lower = max(run.range.lowerBound, segment.range.lowerBound)
                let upper = min(run.range.upperBound, segment.range.upperBound)
                guard lower < upper else { continue }
                if run.hurt { encoder.setFragmentBytes(&hurtFrame, length: MemoryLayout<CameraFrame>.stride, index: 1) }
                sample.drawCalls += drawSorted(buffer, order: blend.order, range: lower..<upper, encoder: encoder)
                if run.hurt { encoder.setFragmentBuffer(uniforms[slot], offset: 0, index: 1) }
            }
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
        frame: inout CameraFrame, sample: inout RuntimeFrame
    ) -> [VisibleGeometry] {
        let camera = submission.camera
        let animatedEntities = submission.animatedEntities
        let isolatedTerrain = submission.isolatedTerrain
        let animatesAllEntities = submission.animatedEntity == nil
        if animatedEntities || isolatedTerrain?.hasAnimatedEntities == true || sceneGeometry.values.contains(where: { $0.motions != nil }) {
            frame.flags |= RenderEntityAnimation
        }
        let ordered = visibleGeometry(for: submission, in: sceneGeometry)
        sample.missingLightColumns = ordered.reduce(0) { $0 + ($1.part.missingSavedLight ? 1 : 0) }
        if frame.flags & RenderEntityAnimation != 0 {
            for column in ordered {
                column.part.motions?.sample(
                    slot: slot, at: submission.entityTime ?? 0,
                    enabled: animatedEntities && (animatesAllEntities || column.animation), clip: submission.entityClip,
                    clipTime: submission.entityClipTime, forward: camera.forward)
            }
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

    private func drawVolumeOverlay(
        _ submission: borrowing DrawableFrame, command: any MTLCommandBuffer, encoder: any MTLRenderCommandEncoder,
        pass: MTLRenderPassDescriptor, depth: any MTLTexture, slot: Int, sample: inout RuntimeFrame
    ) throws -> any MTLRenderCommandEncoder {
        guard let overlay = submission.volumeOverlay else { return encoder }
        encoder.endEncoding()
        let drawn = try volumes.draw(
            overlay, command: command, target: submission.texture, sceneDepth: depth, camera: submission.camera,
            uniforms: uniforms[slot], contours: submission.volumeContours, visibleArea: submission.visibleArea)
        sample.drawCalls += drawn.calls
        sample.quads += drawn.quads
        pass.colorAttachments[0].loadAction = .load
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .dontCare
        guard let continuation = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw WorldError.invalid("Unable to encode scene guides")
        }
        bindSceneEncoder(continuation, submission: submission, slot: slot)
        return continuation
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

    package func draw(_ submission: DrawableFrame, completion: (@Sendable (Double, String?) -> Void)? = nil) {
        defer { submission.encoded?() }
        if submission.presentationIsPrimary { primarySceneIsModel = false }
        let target = submission.texture
        let camera = submission.camera
        lastTransparencySortCPU = 0
        guard !stopped, let slot = freeSlots.popLast() else {
            if metrics.mode != .off { runtime.missed(gpu: true) }
            completion?(0, "Renderer unavailable")
            return
        }
        if let error = prepareInteractionGeometry(submission) {
            freeSlots.append(slot)
            completion?(0, error)
            return
        }
        do {
            try volumes.prepare(submission.volumeOverlay)
        } catch {
            freeSlots.append(slot)
            completion?(0, error.localizedDescription)
            return
        }
        let start = metrics.mode == .off ? nil : CACurrentMediaTime()
        let cpuStart = start.map { _ in clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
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
            return
        }
        let daylight = submission.view.dayTime.map(DaylightPreview.init)
        var frame = sceneCamera(for: submission, slot: slot, daylight: daylight)
        stage(.prepare, &sample)
        let preview = submission.preview ?? (submission.showsPendingEdits ? committedPreview?.preview : nil)
        frame.acceptedPreview = submission.showsPendingEdits && submission.preview == nil && committedPreview != nil ? 1 : 0
        if metrics.mode == .profile {
            sample.requestedDocumentRevision = submission.requestedDocumentRevision
            sample.installedDocumentRevision = installedRevision.values.max()
            sample.pendingTerrainColumns = requiredRevision.reduce(0) {
                $0 + (retained.contains($1.key) && installedRevision[$1.key, default: 0] < $1.value ? 1 : 0)
            }
            if submission.preview != nil {
                sample.previewGeneration = submission.previewGeneration
                sample.previewHasPreparedEdit = submission.previewHasPreparedEdit
            }
            if frame.acceptedPreview == 1 { sample.acceptedPreviewRevision = committedPreview?.revision }
        }
        maskEntities(preview?.entities ?? [])
        let sceneGeometry = submission.isolation == nil ? geometry : submission.isolatedTerrain?.geometry ?? [:]
        let ordered = prepareSceneGeometry(for: submission, in: sceneGeometry, slot: slot, frame: &frame, sample: &sample)
        stage(.cull, &sample)
        withUnsafeBytes(of: &frame) { uniforms[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        updateAnimation(animationBuffers[slot], at: start ?? CACurrentMediaTime(), enabled: submission.view.animatedTextures)
        let pass = Self.scenePass(for: submission, depth: depth, frame: frame, daylight: daylight)
        guard var encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            freeSlots.append(slot)
            completion?(0, "Unable to encode frame")
            return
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
        hasVisibleEffects = sample.effectEmitters > 0
        stage(.effects, &sample)
        do {
            encoder = try drawVolumeOverlay(submission, command: command, encoder: encoder, pass: pass, depth: depth, slot: slot, sample: &sample)
        } catch {
            freeSlots.append(slot)
            completion?(0, error.localizedDescription)
            return
        }
        encoder.pushDebugGroup("Selection and guides")
        drawSelectionBounds(submission, encoder: encoder, hasPreview: preview != nil)
        drawInteractionOutlines(submission, encoder: encoder, slot: slot)
        drawGridGuides(submission, encoder: encoder, slot: slot)
        encoder.popDebugGroup()
        encoder.endEncoding()
        stage(.overlays, &sample)
        let capture = encodeCapture(target, command: command, hasTerrain: !ordered.isEmpty)
        if let cpuStart { sample.encodingCPU = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1_000_000 }
        sample.transparencySortCPU = lastTransparencySortCPU
        stage(.submit, &sample)
        submitFrame(
            submission, command: command, slot: slot, capture: capture, hasTerrain: !ordered.isEmpty, sample: &sample, start: start, completion: completion)
    }

    private func drawSelectionBounds(
        _ submission: borrowing DrawableFrame, encoder: any MTLRenderCommandEncoder, hasPreview: Bool
    ) {
        let camera = submission.camera
        let auras = submission.auras
        func drawOutline(_ box: SelectionUniforms) {
            encoder.setRenderPipelineState(outlinePipeline)
            for (color, width, depth, dashed) in [
                (SIMD4<Float>(0.02, 0.025, 0.02, 0.7), Float(5), selectionDepth, UInt32(1)),
                (SIMD4<Float>(box.color.x, box.color.y, box.color.z, box.color.w * 0.7), Float(3), selectionDepth, UInt32(1)),
                (SIMD4<Float>(0.02, 0.025, 0.02, box.color.w), Float(5), depthRead, UInt32(0)), (box.color, Float(3), depthRead, UInt32(0)),
            ] {
                var box = box
                var width = width
                box.color = color
                box.dashed = dashed
                encoder.setDepthStencilState(depth)
                encoder.setVertexBytes(&box, length: MemoryLayout<SelectionUniforms>.stride, index: 0)
                encoder.setVertexBytes(&width, length: MemoryLayout<Float>.size, index: 4)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 72)
            }
        }

        if let overlay = submission.selection, overlay.showsBounds, !(overlay.box != nil && auras.contains(where: \.selected)) {
            encoder.setCullMode(.none)
            var box = SelectionUniforms(overlay, camera: camera.position)
            encoder.setRenderPipelineState(selectionPipeline)
            encoder.setDepthStencilState(depthRead)
            encoder.setDepthBias(1, slopeScale: 1, clamp: 0.0001)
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
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        let chosen = submission.selection.flatMap { $0.showsBounds ? $0.outline : nil }
        let outlines = [
            (submission.bounds.map { OutlineBox($0) }, SIMD4<Float>(0.3, 0.62, 0.95, 1)),
            (submission.pending.map { OutlineBox($0) }, SIMD4<Float>(1, 0.85, 0.12, 0.6)),
            (submission.hover, SIMD4<Float>(1, 1, 1, 0.9)),
        ]
        for case (let box?, let color) in outlines where box != chosen {
            let outline = SelectionUniforms(box: box, camera: camera.position, color: color)
            encoder.setCullMode(.none)
            drawOutline(outline)
        }
        if submission.showsPendingEdits {
            let excluded = submission.preview == nil ? committedPreview?.revision : nil
            let tones: [(PreviewHandoffs.Tone, SIMD4<Float>)] = [
                (.change, SIMD4(0.1, 0.8, 1, 0.8)), (.removal, SIMD4(1, 0.2, 0.15, 0.8)), (.mixed, SIMD4(0.9, 0.9, 0.9, 0.8)),
            ]
            for (tone, color) in tones {
                for bounds in previewHandoffs.bounds(excluding: excluded, tone: tone) {
                    encoder.setCullMode(.none)
                    drawOutline(SelectionUniforms(box: OutlineBox(bounds), camera: camera.position, color: color))
                }
            }
        }
        for bounds in submission.stampBounds.prefix(64) {
            encoder.setCullMode(.none)
            drawOutline(SelectionUniforms(box: OutlineBox(bounds), camera: camera.position, color: SIMD4(1, 0.85, 0.12, 0.9)))
        }
    }

    private func drawInteractionOutlines(
        _ submission: borrowing DrawableFrame, encoder: any MTLRenderCommandEncoder, slot: Int
    ) {
        let camera = submission.camera
        if let markers = submission.entityStroke, let geometry = entityStrokeGeometry, geometry.id == markers.id, geometry.count == markers.count {
            encoder.setCullMode(.none)
            encoder.setRenderPipelineState(entityStrokePipeline)
            encoder.setVertexBuffer(geometry.buffer, offset: 0, index: 0)
            var origin = SIMD4(SIMD3<Float>(markers.origin.vector - camera.position), 0)
            var segments: UInt32 = 24
            encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.setVertexBytes(&segments, length: MemoryLayout<UInt32>.stride, index: 5)
            for (tint, thickness, depth) in [
                (SIMD4<Float>(1, 0.85, 0.12, 0.2), Float(2), selectionDepth),
                (SIMD4<Float>(0.02, 0.025, 0.02, 1), Float(4), depthRead),
                (SIMD4<Float>(1, 0.85, 0.12, 1), Float(2), depthRead),
            ] {
                var tint = tint
                var thickness = thickness
                encoder.setDepthStencilState(depth)
                encoder.setVertexBytes(&tint, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setVertexBytes(&thickness, length: MemoryLayout<Float>.stride, index: 4)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: Int(segments) * 3 * 6, instanceCount: geometry.count)
            }
        }
        func drawBrushOutline(buffer: any MTLBuffer, count: Int, center: BlockPosition, tint: SIMD4<Float>) {
            encoder.setRenderPipelineState(brushOutlinePipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            var origin = SIMD4(SIMD3<Float>(center.vector - camera.position), 0)
            encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            for (color, width, depth) in [
                (SIMD4(tint.x, tint.y, tint.z, 0.25), Float(2), selectionDepth),
                (SIMD4<Float>(0.02, 0.025, 0.02, 1), Float(4), depthRead), (tint, Float(2), depthRead),
            ] {
                var color = color
                var width = width
                encoder.setDepthStencilState(depth)
                encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setVertexBytes(&width, length: MemoryLayout<Float>.size, index: 4)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count * 3)
            }
        }
        if let outline = submission.strokeOutline, let geometry = strokeGeometry, geometry.id == outline.id {
            let tint: SIMD4<Float> = outline.erase ? SIMD4(1, 0.25, 0.18, 1) : SIMD4(0.1, 0.8, 1, 1)
            drawBrushOutline(buffer: geometry.buffer, count: geometry.count, center: outline.origin, tint: tint)
        }
        if let brush = submission.brush, let geometry = brushGeometry, geometry.settings == brush.settings {
            drawBrushOutline(
                buffer: geometry.buffer, count: geometry.count, center: brush.center, tint: brush.erase ? SIMD4(1, 0.25, 0.18, 1) : SIMD4(0.1, 0.8, 1, 1))
        }
        var auraOffset = 0
        for aura in submission.auras {
            let points = aura.shape.lines
            let bytes = points.count * MemoryLayout<SIMD4<Float>>.stride
            guard bytes + auraOffset <= auraBuffers[slot].length else { continue }
            points.withUnsafeBytes { auraBuffers[slot].contents().advanced(by: auraOffset).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            encoder.setCullMode(.none)
            encoder.setRenderPipelineState(brushOutlinePipeline)
            encoder.setVertexBuffer(auraBuffers[slot], offset: auraOffset, index: 0)
            let tint: SIMD4<Float> = aura.selected ? SIMD4(1, 0.85, 0.12, 1) : SIMD4(1, 1, 1, 0.9)
            var origin = SIMD4(SIMD3<Float>(aura.shape.origin - camera.position), 0)
            encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            for (color, width, depth) in [
                (SIMD4(tint.x, tint.y, tint.z, 0.3), Float(3), selectionDepth),
                (SIMD4<Float>(0.02, 0.025, 0.02, 1), Float(5), depthRead), (tint, Float(3), depthRead),
            ] {
                var color = color
                var width = width
                encoder.setDepthStencilState(depth)
                encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.setVertexBytes(&width, length: MemoryLayout<Float>.size, index: 4)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: points.count * 3)
            }
            auraOffset += bytes
        }
    }

    private func drawGridGuides(
        _ submission: borrowing DrawableFrame, encoder: any MTLRenderCommandEncoder, slot: Int
    ) {
        let camera = submission.camera
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        if let guides = submission.guides {
            if let bounds = guides.buildPlane {
                let lower = SIMD3<Float>(bounds.lower.vector - camera.position)
                let upper = SIMD3<Float>(bounds.upper.vector + 1 - camera.position)
                let plane = [
                    SIMD4(lower.x, Float(Double(guides.planeY ?? bounds.lower.y) - camera.position.y), lower.z, 0),
                    SIMD4(upper, 0), SIMD4(Float(-camera.position.x), Float(-camera.position.z), 0, 0),
                ]
                encoder.setCullMode(.none)
                encoder.setRenderPipelineState(buildGridPipeline)
                encoder.setDepthStencilState(depthRead)
                plane.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            let points = guides.vertices(camera: camera.position)
            if !points.isEmpty, points.count * MemoryLayout<SIMD4<Float>>.stride <= guideBuffers[slot].length {
                points.withUnsafeBytes { guideBuffers[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
                encoder.setCullMode(.none)
                encoder.setRenderPipelineState(guidePipeline)
                encoder.setDepthStencilState(depthRead)
                encoder.setVertexBuffer(guideBuffers[slot], offset: 0, index: 0)
                encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: points.count)
            }
        }
    }

    private func presented(at time: Double, terrain: Bool, inputAt: Double?, context: FrameContext, presentationID: UUID?, frameID: UInt64?) {
        metrics.presented(at: time, terrain: terrain, inputAt: inputAt)
        runtime.presented(at: time, context: context, presentationID: presentationID, frameID: frameID)
    }
    package func missedFrameRequest() { if metrics.mode != .off { runtime.missed() } }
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
