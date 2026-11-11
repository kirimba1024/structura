import Foundation

struct MapRasterCopy {
    let rect: MapPixelRect
    let offset: SIMD3<Int>
    let sourceWidth: Int
    let targetWidth: Int

    func replace(_ source: Data, in target: inout Data, stride: Int) {
        guard target.withUnsafeBytes({ destination in source.withUnsafeBytes { differs($0, from: destination, stride: stride) } }) else { return }
        target.withUnsafeMutableBytes { destination in source.withUnsafeBytes { copy($0, into: destination, stride: stride) } }
    }

    func replace<Value: BitwiseCopyable>(_ source: [Value], in target: inout [Value]) {
        let stride = MemoryLayout<Value>.stride
        guard
            target.withUnsafeBufferPointer({ destination in
                source.withUnsafeBufferPointer { differs(UnsafeRawBufferPointer($0), from: UnsafeRawBufferPointer(destination), stride: stride) }
            })
        else { return }
        target.withUnsafeMutableBufferPointer { destination in
            source.withUnsafeBufferPointer { copy(UnsafeRawBufferPointer($0), into: UnsafeMutableRawBufferPointer(destination), stride: stride) }
        }
    }

    private func differs(_ source: UnsafeRawBufferPointer, from target: UnsafeRawBufferPointer, stride: Int) -> Bool {
        for y in rect.y..<(rect.y + rect.height) {
            let from = (rect.x - offset.x + (y - offset.y) * sourceWidth) * stride
            let to = (rect.x + y * targetWidth) * stride
            if memcmp(source.baseAddress!.advanced(by: from), target.baseAddress!.advanced(by: to), rect.width * stride) != 0 { return true }
        }
        return false
    }

    private func copy(_ source: UnsafeRawBufferPointer, into target: UnsafeMutableRawBufferPointer, stride: Int) {
        for y in rect.y..<(rect.y + rect.height) {
            let from = (rect.x - offset.x + (y - offset.y) * sourceWidth) * stride
            let to = (rect.x + y * targetWidth) * stride
            memcpy(target.baseAddress!.advanced(by: to), source.baseAddress!.advanced(by: from), rect.width * stride)
        }
    }
}
