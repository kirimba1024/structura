import Foundation

package func makeTestWorld(block: String = "minecraft:stone") throws -> URL {
    let world = FileManager.default.temporaryDirectory.appendingPathComponent("structura-native-\(UUID().uuidString)")
    let regions = world.appendingPathComponent("region")
    try FileManager.default.createDirectory(at: regions, withIntermediateDirectories: true)
    func text(_ s: String) -> [UInt8] { [UInt8(s.utf8.count >> 8), UInt8(s.utf8.count & 255)] + s.utf8 }
    func int(_ n: UInt32) -> [UInt8] { [UInt8(n >> 24), UInt8((n >> 16) & 255), UInt8((n >> 8) & 255), UInt8(n & 255)] }
    var nbt: [UInt8] = [10, 0, 0]
    nbt += [3] + text("DataVersion") + int(3955)
    nbt += [3] + text("xPos") + int(0) + [3] + text("zPos") + int(0)
    nbt += [9] + text("sections") + [10] + int(1) + [1] + text("Y") + [0]
    nbt += [10] + text("block_states") + [9] + text("palette") + [10] + int(1)
    nbt += [8] + text("Name") + text(block) + [0, 0, 0, 0]
    var region = Data(repeating: 0, count: 12288)
    region.replaceSubrange(0..<4, with: [0, 0, 2, 1])
    let payload = int(UInt32(nbt.count + 1)) + [3] + nbt
    region.replaceSubrange(8192..<(8192 + payload.count), with: payload)
    try region.write(to: regions.appendingPathComponent("r.0.0.mca"))
    return world
}
