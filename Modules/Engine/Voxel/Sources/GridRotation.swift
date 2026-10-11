import WorldModel
import Foundation

package struct GridRotation: Hashable, Sendable {
    private let x: SIMD3<Int>
    private let y: SIMD3<Int>
    private let z: SIMD3<Int>
    package static let identity = Self(x: SIMD3(1,0,0),y: SIMD3(0,1,0),z: SIMD3(0,0,1))

    package func vector(_ point: SIMD3<Int>) -> SIMD3<Int> {
        let first = x &* point.x,second = y &* point.y,third = z &* point.z
        return first &+ second &+ third
    }

    package func rotated(around axis: BlockAxis,quarters: Int) -> Self {
        let transform = BlockTransform(axis: axis,mirror: false)
        var result = self
        for _ in 0..<((quarters%4+4)%4) {
            result = Self(x: transform.vector(result.x),y: transform.vector(result.y),z: transform.vector(result.z))
        }
        return result
    }

    package func originOffset(size: SIMD3<Int>) -> SIMD3<Int> {
        let pivot = Self.pivotTwice(size),end = vector(size)
        return (pivot &- vector(pivot))/2 &+ SIMD3(min(0,end.x),min(0,end.y),min(0,end.z))
    }

    package func pivot(size: SIMD3<Int>) -> SIMD3<Double> {
        let end = vector(size)
        return SIMD3<Double>(vector(Self.pivotTwice(size)))/2-SIMD3<Double>(Double(min(0,end.x)),Double(min(0,end.y)),Double(min(0,end.z)))
    }

    private static func pivotTwice(_ size: SIMD3<Int>) -> SIMD3<Int> {
        let odd = (0..<3).filter { size[$0]%2 != 0 }.count >= 2
        return SIMD3((0..<3).map { (size[$0]%2 != 0) == odd ? size[$0] : size[$0]-1 })
    }

    package static func euler(_ quarters: SIMD3<Int>) -> Self {
        identity.rotated(around: .x,quarters: quarters.x).rotated(around: .y,quarters: quarters.y).rotated(around: .z,quarters: quarters.z)
    }
    package var angles: SIMD3<Int> { Self.eulerAngles[self] ?? .zero }

    private static let eulerAngles: [Self: SIMD3<Int>] = {
        var values: [Self: SIMD3<Int>] = [:]
        for x in [0,1,-1,2] {
            for y in [0,1,-1,2] {
                for z in [0,1,-1,2] {
                    let angles = SIMD3(x,y,z),rotation = euler(angles)
                    let cost = abs(x)+abs(y)+abs(z)
                    if values[rotation].map({ (abs($0.x)+abs($0.y)+abs($0.z))/90 > cost }) ?? true { values[rotation] = angles &* 90 }
                }
            }
        }
        return values
    }()

    package var steps: [BlockAxis] { Self.paths[self] ?? [] }

    private static let paths: [Self: [BlockAxis]] = {
        var paths: [Self: [BlockAxis]] = [.identity: []],queue: [Self] = [.identity],index = 0
        while index < queue.count {
            let rotation = queue[index]; index += 1
            for axis in [BlockAxis.y,.x,.z] {
                let next = rotation.rotated(around: axis,quarters: 1)
                if paths[next] == nil { paths[next] = paths[rotation]!+[axis]; queue.append(next) }
            }
        }
        return paths
    }()
}
