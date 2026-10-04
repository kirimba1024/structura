import Foundation

struct MapOverviewSample: Sendable {
    let address: ColumnAddress
    let lower: ColumnAddress
    let size: Int
    var alternatives: [ColumnAddress] = []
}

enum MapOverviewPlan {
    static func passes(_ points: [ColumnAddress],resolutions: [Int] = [8,32,128]) -> [[MapOverviewSample]] {
        guard let minX = points.map(\.x).min(),let maxX = points.map(\.x).max(),let minZ = points.map(\.z).min(),let maxZ = points.map(\.z).max() else { return [] }
        let span = max(maxX-minX+1,maxZ-minZ+1)
        var sizes = [Int]()
        for resolution in resolutions {
            var size = 1
            while size*resolution < span { size *= 2 }
            if sizes.last != size { sizes.append(size) }
        }
        return sizes.map { size in
            var samples: [ColumnAddress: [ColumnAddress]] = [:]
            for point in points {
                let bucket = ColumnAddress(x: floorDiv(point.x,size)*size,z: floorDiv(point.z,size)*size)
                func distance(_ p: ColumnAddress) -> Int { abs(p.x*2-(bucket.x*2+size-1))+abs(p.z*2-(bucket.z*2+size-1)) }
                var candidates = samples[bucket] ?? []
                candidates.append(point)
                candidates.sort { distance($0) == distance($1) ? $0 < $1 : distance($0) < distance($1) }
                samples[bucket] = Array(candidates.prefix(4))
            }
            return samples.keys.sorted().map { MapOverviewSample(address: samples[$0]![0],lower: $0,size: size,alternatives: Array(samples[$0]!.dropFirst())) }
        }
    }
}
