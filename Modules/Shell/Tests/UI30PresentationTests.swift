import Analysis
import AppKit
import Assets
import CoreText
import Concurrency
import DataUI
import Formats
import MapsCore
import Meshing
import Metal
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd
@testable import Shell

@MainActor final class UI30PresentationTests: XCTestCase {
    func testDenseSavedTargetAndUnknownTypeKeepTheMiniInspectorWithinItsBudget() async throws {
        registerFont()
        let materials = try TestResources.java1211Materials(),art = try await NativeCommandTestImages.load().images
        let fields: [String:NBT] = ["id":.string("minecraft:skeleton"),"Pos":.list(type: 6,[.double(0.5),.double(1),.double(0.5)]),
            "Health":.float(17.5),"attributes":.list(type: 10,[.compound(["id":.string("minecraft:generic.max_health"),"base":.double(40)])]),
            "equipment":.compound(["mainhand":.compound(["id":.string("minecraft:bow"),"count":.int(1)]),"head":.compound(["id":.string("minecraft:iron_helmet"),"count":.int(1)])]),
            "active_effects":.list(type: 10,[.compound(["id":.string("minecraft:poison"),"amplifier":.byte(1),"duration":.int(200)]),.compound(["id":.string("minecraft:speed"),"amplifier":.byte(2),"duration":.int(600)])])]
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,[.compound(fields)])).first)
        let geometry = MapGeometry(bounds: .init(.zero,.init(x: 0,y: 15,z: 0)),projection: .top,mode: .surface,plane: 0)
        let surface = MapFrame(origin: .init(x: 0,z: 0),width: 1,pixels: Data([255,255,255,255]),loaded: 1,total: 1,geometry: geometry,depths: [3])
        let depth = MapMarkerLayout.heightBelowSurface(.init(name: "Skeleton",position: .init(x: 0,y: 1,z: 0),entity: entity),frame: surface)
        XCTAssertEqual(depth,12)
        let status = EntityStatus(entity: entity,name: "Skeleton sentinel of the old northern gate",guide: materials.guide,belowSurface: depth)
        XCTAssertEqual(status.health,17.5); XCTAssertEqual(status.maximumHealth,40); XCTAssertEqual(status.equipment.count,2)
        let mesh = try SurfaceMesh.build(entity: EntityTransform.aligned(entity),materials: materials)
        let model = try SelectionModel.build(mesh,materials: materials),device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0),ready = try await renderer.prepareModel(model)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 128,height: 128,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor)),orbit = ModelOrbit()
        let frame = ModelFrame(texture: target,eye: orbit.eye(center: model.center,halfExtent: model.halfExtent,aspect: 1,projectionTangent: CameraSnapshot.tangent),center: model.center,aspect: 1,animatedTextures: false,animatedEntities: false,time: 0,transparentBackground: true)
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
            Task { let accepted = await renderer.drawModel(frame,model: ready,onFailure: { XCTFail($0) }) { done.resume() }; XCTAssertTrue(accepted) }
        }
        let image = try capture(target)
        await renderer.finish()
        let unknown = EntityStatus(entity: WorldEntity(id: "workshop:cloud_sheep",position: .zero,yaw: 0,data: .compound(["Health":.float(40)])),name: "Cloud sheep")
        for size in [CGSize(width: 1040,height: 480),CGSize(width: 1480,height: 900)] { for dark in [false,true] {
            let content = TargetInspectorContent(name: status.name,image: nil,status: status,facts: [],materials: materials,
                model: AnyView(Image(decorative: image,scale: 1).resizable().interpolation(.none).scaledToFit()))
            let card = NSHostingView(rootView: content.environment(\.actionIconImages,art).hoverHints())
            card.frame = CGRect(x: 0,y: 0,width: 224,height: 72); card.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(card.fittingSize.height,72.5); XCTAssertLessThanOrEqual(card.fittingSize.width,224.5)
            let root = ZStack(alignment: .topTrailing) {
                (dark ? Color(red: 0.10,green: 0.13,blue: 0.18) : Color(red: 0.72,green: 0.84,blue: 0.90))
                VStack(alignment: .trailing,spacing: 4) {
                    Text("X 0.5 · Y 1 · Z 0.5").font(Appearance.note)
                    content
                    TargetInspectorContent(name: unknown.name,image: nil,status: unknown,facts: [],materials: materials)
                }.padding(.top,128).padding(.trailing,328)
            }.environment(\.actionIconImages,art).hoverHints()
            let host = NSHostingView(rootView: root.frame(width: size.width,height: size.height))
            host.frame = CGRect(origin: .zero,size: size); host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(180)); host.layoutSubtreeIfNeeded()
            try save(host,name: "target-dense-\(Int(size.width))-\(dark ? "dark" : "light")")
        } }
        let small = NSHostingView(rootView: TargetInspectorContent(name: unknown.name,image: nil,status: unknown,facts: [],materials: materials))
        small.frame = CGRect(x: 0,y: 0,width: 224,height: 72); small.layoutSubtreeIfNeeded()
        XCTAssertLessThan(small.fittingSize.height,52)
        XCTAssertNil(unknown.maximumHealth); XCTAssertTrue(unknown.name.contains("workshop:cloud_sheep"))
        XCTAssertEqual(entity.data,.compound(fields))
    }

    private func capture(_ texture: any MTLTexture) throws -> CGImage {
        var pixels = [UInt8](repeating: 0,count: texture.width*texture.height*4)
        texture.getBytes(&pixels,bytesPerRow: texture.width*4,from: MTLRegionMake2D(0,0,texture.width,texture.height),mipmapLevel: 0)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(CGImage(width: texture.width,height: texture.height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: texture.width*4,space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little),provider: provider,decode: nil,shouldInterpolate: false,intent: .defaultIntent))
    }

    private func registerFont() {
        if let font = PixelUI.bundle.url(forResource: "Monocraft",withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL,.process,nil) }
    }

    private func save(_ host: NSView,name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1,2] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(host.bounds.width)*scale,pixelsHigh: Int(host.bounds.height)*scale,bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
            bitmap.size = host.bounds.size; host.cacheDisplay(in: host.bounds,to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name+"-\(scale)x.png"))
        }
    }
}
