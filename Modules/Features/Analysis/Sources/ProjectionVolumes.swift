import Meshing
import RenderStyle
import Voxel
import WorldModel

package struct ProjectionVolumes: Sendable {
    let data: ProjectionVolumeData
    let overlay: VolumeOverlay?
}

package struct ProjectionVolumeData: Sendable {
    let envelope: StructureEnvelope?
    let origin: BlockPosition
    let size: SIMD3<Int>
    let sourceSize: SIMD3<Int>
    let sourceOffset: SIMD3<Int>
    let ground: Int?
    let includesVolumes: Bool
    let includesGround: Bool
    var byteCount: Int { (envelope?.envelope.count ?? 0) * 3 }

    func supports(_ layers: ProjectionLayers) -> Bool {
        (layers.isDisjoint(with: .volumes) || includesVolumes) && (!layers.contains(.ground) || includesGround)
    }

    init(_ value: BlockClipboard, origin: BlockPosition, layers: ProjectionLayers, check: @Sendable () throws -> Void) throws {
        includesVolumes = !layers.isDisjoint(with: .volumes)
        includesGround = includesVolumes || layers.contains(.ground)
        envelope = includesVolumes ? try StructureEnvelope.compute(value, check: check) : nil
        let offset = envelope?.offset ?? .zero
        self.origin = BlockPosition(x: origin.x - offset.x, y: origin.y - offset.y, z: origin.z - offset.z)
        size = envelope?.size ?? value.size
        sourceSize = value.size
        sourceOffset = offset
        ground = try (envelope?.groundY ?? (includesGround ? StructureEnvelope.groundLevel(value, check: check) : nil)).map { origin.y + $0 }
    }
}

extension SelectionProjections {
    static func prepareVolumes(
        _ value: BlockClipboard, origin: BlockPosition, layers: ProjectionLayers, scope: ProjectionScope,
        cached: ProjectionVolumeData? = nil, section: VolumeSection? = nil, check: @Sendable () throws -> Void
    ) throws -> ProjectionVolumes? {
        try check()
        guard !layers.isEmpty else { return nil }
        try value.validate()
        let data = try cached.flatMap { $0.supports(layers) ? $0 : nil } ?? ProjectionVolumeData(value, origin: origin, layers: layers, check: check)
        let overlay = scope == .structure ? try volumeOverlay(data, layers: layers, section: section, check: check) : nil
        return ProjectionVolumes(data: data, overlay: overlay)
    }

    static func volumeOverlay(
        _ data: ProjectionVolumeData, layers: ProjectionLayers, section: VolumeSection? = nil,
        check: @Sendable () throws -> Void
    ) throws -> VolumeOverlay? {
        guard section.map({ (0..<3).contains($0.axis) }) != false else { throw WorldError.invalid("Invalid volume section axis") }
        var parts: [VolumeOverlay.Part] = []
        var remaining = VolumeOverlay.pointLimit - (data.ground != nil && layers.contains(.ground) ? 6 : 0)
        let localSection = section.map {
            VolumeSection(axis: $0.axis, position: $0.position - [data.origin.x, data.origin.y, data.origin.z][$0.axis], reversed: $0.reversed)
        }
        if let envelope = data.envelope {
            for style in styles where layers.contains(style.layer) {
                let mask = style.layer == .cavern ? envelope.cavern : style.layer == .aura ? envelope.aura : envelope.envelope
                let points = try VolumeOverlay.surface(mask, size: data.size, maximumPoints: remaining, section: localSection, check: check)
                if !points.isEmpty {
                    let color = SIMD3<Float>(style.color / 255)
                    parts.append(.init(points: points, color: SIMD4(color, Float(style.opacity)), kind: UInt32(style.layer.rawValue)))
                    remaining -= points.count
                }
            }
        }
        if let ground = data.ground, layers.contains(.ground) {
            let y = Float(ground - data.origin.y + 1)
            let x0 = Float(data.sourceOffset.x - 1)
            let z0 = Float(data.sourceOffset.z - 1)
            let x1 = Float(data.sourceOffset.x + data.sourceSize.x + 1)
            let z1 = Float(data.sourceOffset.z + data.sourceSize.z + 1)
            let a = SIMD4<Float>(x0, y, z0, 3)
            let b = SIMD4<Float>(x1, y, z0, 3)
            let c = SIMD4<Float>(x1, y, z1, 3)
            let d = SIMD4<Float>(x0, y, z1, 3)
            parts.insert(.init(points: [a, b, c, a, c, d], color: SIMD4(1, 0.45, 0.03, 0.3), kind: UInt32(RenderVolumeGround)), at: 0)
        }
        return parts.isEmpty ? nil : VolumeOverlay(origin: data.origin, parts: parts)
    }

    static func section(_ sheet: ProjectionSheet, layers: ProjectionLayers, section: VolumeSection?, check: @Sendable () throws -> Void) throws
        -> ProjectionSheet
    {
        let overlay = try sheet.volumeData.flatMap { try volumeOverlay($0, layers: layers, section: section, check: check) }
        return ProjectionSheet(
            views: sheet.views, groundY: sheet.groundY, cavernRadius: sheet.cavernRadius, limitations: sheet.limitations,
            volumeOverlay: overlay, volumeData: sheet.volumeData)
    }
}
