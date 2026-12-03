import Assets
import Compression
import CryptoKit
import Foundation
import MapsCore
import Meshing
import RenderStyle
import WorldModel

package enum TerrainPacketCodec {
    package static let maximumBytes = 16 << 20
    private static let recordHeaderBytes = 9
    private static let checksumBytes = 32
    static let recordOverheadBytes = recordHeaderBytes + checksumBytes
    private static let maximumHeaderBytes = 1 << 20
    private static let quadStride = MemoryLayout<TerrainQuad>.stride
    private struct Billboard: Codable {
        let value: EntityBillboard.Orientation
        let placement: EntityPartTransform
    }
    private struct Header: Codable {
        let address: ColumnAddress
        let minimumY: Int
        let maximumY: Int
        let opaque: Int
        let translucent: Int
        let objects: Int
        let fingerprint: UInt32
        let approximations: [String]
        let entityRanges: [EntityMeshRange]
        let overlays: Int
        let issues: [String]?
        let weather: [WeatherColumn]?
        let effects: [EntityEffect]?
        let billboards: [Billboard]?
        let sectionDiagnostics: [Int: TerrainSectionDiagnostics]?
    }

    package static func encode(_ packet: TerrainPacket) throws -> Data? {
        guard packet.byteCount < maximumBytes, packet.minimumY >= -4096, packet.maximumY <= 4096,
            packet.billboards.allSatisfy(\.valid),
            packet.objects.allSatisfy({ Int($0.billboardIndex) <= packet.billboards.count })
        else { return nil }
        let header = try JSONEncoder().encode(
            Header(
                address: packet.address, minimumY: packet.minimumY,
                maximumY: packet.maximumY, opaque: packet.opaque.count, translucent: packet.translucent.count,
                objects: packet.objects.count, fingerprint: packet.sourceFingerprint, approximations: packet.approximateStates.sorted(),
                entityRanges: packet.entityRanges, overlays: packet.overlays.count, issues: packet.issues.isEmpty ? nil : packet.issues.sorted(),
                weather: packet.weather.isEmpty ? nil : packet.weather, effects: packet.effects.isEmpty ? nil : packet.effects,
                billboards: packet.billboards.isEmpty ? nil : packet.billboards.map { Billboard(value: $0.orientation, placement: $0.placement) },
                sectionDiagnostics: packet.sectionDiagnostics))
        guard header.count <= maximumHeaderBytes else { return nil }
        var raw = Data()
        append(UInt32(header.count), to: &raw)
        raw.append(header)
        packet.opaque.withUnsafeBytes { raw.append(contentsOf: $0) }
        packet.translucent.withUnsafeBytes { raw.append(contentsOf: $0) }
        packet.objects.withUnsafeBytes { raw.append(contentsOf: $0) }
        packet.overlays.withUnsafeBytes { raw.append(contentsOf: $0) }
        guard raw.count <= maximumBytes else { return nil }
        var compressed = Data(count: raw.count)
        let count = compressed.withUnsafeMutableBytes { output in
            raw.withUnsafeBytes { input in
                compression_encode_buffer(
                    output.bindMemory(to: UInt8.self).baseAddress!, raw.count,
                    input.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_LZFSE)
            }
        }
        var record = Data("STQ7".utf8)
        record.append(count == 0 ? 0 : 1)
        append(UInt32(raw.count), to: &record)
        if count > 0 {
            compressed.count = count
            record.append(compressed)
        } else {
            record.append(raw)
        }
        record.append(contentsOf: SHA256.hash(data: record))
        return record
    }

    package static func decode(_ record: Data, address: ColumnAddress, layerCount: Int, modelCount: Int = 0) throws -> TerrainPacket {
        func invalid() -> WorldError { .invalid("Invalid terrain cache record") }
        guard record.count >= recordOverheadBytes, record.count <= maximumBytes + recordOverheadBytes,
            record.prefix(4) == Data("STQ7".utf8),
            Data(SHA256.hash(data: record.dropLast(checksumBytes))) == record.suffix(checksumBytes)
        else { throw invalid() }
        let size = Int(integer(record, at: 5))
        guard size >= 4, size <= maximumBytes else { throw invalid() }
        let body = Data(record[recordHeaderBytes..<(record.count - checksumBytes)])
        let raw: Data
        switch record[4] {
        case 0:
            guard body.count == size else { throw invalid() }
            raw = body
        case 1:
            guard !body.isEmpty else { throw invalid() }
            var decoded = Data(count: size)
            let count = decoded.withUnsafeMutableBytes { output in
                body.withUnsafeBytes { input in
                    compression_decode_buffer(
                        output.bindMemory(to: UInt8.self).baseAddress!, size,
                        input.bindMemory(to: UInt8.self).baseAddress!, body.count, nil, COMPRESSION_LZFSE)
                }
            }
            guard count == size else { throw invalid() }
            raw = decoded
        default: throw invalid()
        }
        let headerSize = Int(integer(raw, at: 0))
        guard headerSize <= maximumHeaderBytes, headerSize <= raw.count - 4 else { throw invalid() }
        let h = try JSONDecoder().decode(Header.self, from: raw.subdata(in: 4..<(4 + headerSize)))
        guard (h.weather?.count ?? 0) <= 256, h.weather?.allSatisfy(\.valid) != false else { throw invalid() }
        guard (h.effects?.count ?? 0) <= EntityEffect.columnLimit, h.effects?.allSatisfy(\.valid) != false else { throw invalid() }
        guard (h.billboards?.count ?? 0) <= Int(RenderBillboardLimit) else { throw invalid() }
        let billboards = (h.billboards ?? []).map { EntityBillboard(orientation: $0.value, placement: $0.placement.matrix) }
        guard billboards.allSatisfy(\.valid) else { throw invalid() }
        var previousEnd = 0
        for entity in h.entityRanges {
            guard entity.key.count == 32, !entity.quads.isEmpty, entity.quads.lowerBound >= previousEnd,
                entity.quads.upperBound <= h.objects
            else { throw invalid() }
            previousEnd = entity.quads.upperBound
        }
        guard h.address == address, h.minimumY >= -4096, h.maximumY <= 4096, h.minimumY < h.maximumY,
            h.opaque >= 0, h.translucent >= 0, h.opaque <= maximumBytes / quadStride, h.translucent <= maximumBytes / quadStride,
            h.objects >= 0, h.objects <= maximumBytes / MemoryLayout<ObjectQuad>.stride,
            h.overlays >= 0, h.overlays <= maximumBytes / quadStride,
            raw.count == 4 + headerSize + (h.opaque + h.translucent + h.overlays) * quadStride + h.objects * MemoryLayout<ObjectQuad>.stride
        else { throw invalid() }
        func quads(_ offset: Int, _ count: Int) throws -> [TerrainQuad] {
            let result = [TerrainQuad](unsafeUninitializedCapacity: count) { buffer, initialized in
                if count > 0 {
                    raw.withUnsafeBytes { bytes in
                        UnsafeMutableRawPointer(buffer.baseAddress!).copyMemory(from: bytes.baseAddress! + offset, byteCount: count * quadStride)
                    }
                }
                initialized = count
            }
            guard
                result.allSatisfy({ q in
                    let face = Int(q.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask)
                    let x = Int(RenderPositionX(q.position))
                    let y = Int(RenderPositionY(q.position))
                    let z = Int(RenderPositionZ(q.position))
                    guard Int(q.surface & RenderTextureMask) < layerCount, x < 16, z < 16, y >= h.minimumY, y < h.maximumY else { return false }
                    if q.shape & (RenderFluidShape | RenderMergedShape) == FluidSurface.flag {
                        return face < 6 && q.shape & RenderFluidReservedMask == 0 && (q.shape & RenderFluidFlowFlag == 0 || face == 3)
                    }
                    if RenderIsFaceClip(q.shape) != 0 { return face < 6 && TerrainFaceClip.valid(q.shape) }
                    if q.shape & RenderMergedShape == 0 { return q.shape < UInt32(modelCount) + RenderModelShapeOffset }
                    guard face < 6, q.shape & RenderMergedReservedMask == RenderMergedShape else { return false }
                    if q.shape & RenderMergedFluidFlag != 0 {
                        guard face == 2 || face == 3, q.shape & RenderLegacyWaterFlag == 0 else { return false }
                    } else if q.shape & RenderMergedFluidReservedMask != 0 {
                        return false
                    }
                    let width = Int(RenderMergedWidth(q.shape))
                    let height = Int(RenderMergedHeight(q.shape))
                    let u = face < 2 ? z : x
                    let v = face < 2 || face > 3 ? y & 15 : z
                    return u + width <= 16 && v + height <= 16 && (face == 2 || face == 3 || y + height <= h.maximumY)
                })
            else { throw invalid() }
            return result
        }
        let objects = [ObjectQuad](unsafeUninitializedCapacity: h.objects) { buffer, initialized in
            if h.objects > 0 {
                raw.withUnsafeBytes { bytes in
                    UnsafeMutableRawPointer(buffer.baseAddress!).copyMemory(
                        from: bytes.baseAddress! + 4 + headerSize + (h.opaque + h.translucent) * quadStride,
                        byteCount: h.objects * MemoryLayout<ObjectQuad>.stride)
                }
            }
            initialized = h.objects
        }
        guard objects.allSatisfy({ $0.valid && Int($0.billboardIndex) <= billboards.count && ($0.texture.map { $0 < layerCount } ?? true) }) else {
            throw invalid()
        }
        var packet = try TerrainPacket(
            address: address, opaque: quads(4 + headerSize, h.opaque),
            translucent: quads(4 + headerSize + h.opaque * quadStride, h.translucent), minimumY: h.minimumY, maximumY: h.maximumY,
            sourceFingerprint: h.fingerprint, approximateStates: Set(h.approximations), objects: objects, entityRanges: h.entityRanges,
            overlays: quads(4 + headerSize + (h.opaque + h.translucent) * quadStride + h.objects * MemoryLayout<ObjectQuad>.stride, h.overlays),
            issues: Set(h.issues ?? []))
        packet.weather = h.weather ?? []
        packet.effects = h.effects ?? []
        packet.billboards = billboards
        packet.sectionDiagnostics = h.sectionDiagnostics
        packet.renderIdentity = UUID()
        return packet
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }
    private static func integer(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }
}
