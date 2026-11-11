import Foundation
import WorldModel

package struct RegionSectors {
    private var occupied: [Bool]
    private let locations: [Int: Range<Int>]

    package init(_ data: Data) throws {
        var occupied = [Bool](repeating: false, count: data.count / 4096)
        occupied[0] = true
        occupied[1] = true
        var locations: [Int: Range<Int>] = [:]
        var input = BinaryInput(Data(data.prefix(4096)))
        for index in 0..<1024 {
            let location = try input.u32()
            if location == 0 { continue }
            let sector = Int(location >> 8)
            let count = Int(location & 255)
            guard sector >= 2, count > 0, sector + count <= occupied.count else {
                throw WorldError.invalid("Invalid region sector allocation")
            }
            let range = sector..<(sector + count)
            guard range.allSatisfy({ !occupied[$0] }) else {
                throw WorldError.invalid("Overlapping region sectors")
            }
            for sector in range { occupied[sector] = true }
            locations[index] = range
        }
        self.locations = locations
        self.occupied = occupied
    }

    package mutating func release(_ index: Int) {
        for sector in locations[index] ?? 0..<0 { occupied[sector] = false }
    }

    package mutating func allocate(_ count: Int, for index: Int) -> Int {
        let preferred = locations[index]?.lowerBound
        let start: Int
        if let preferred, preferred + count <= occupied.count,
            (preferred..<(preferred + count)).allSatisfy({ !occupied[$0] })
        {
            start = preferred
        } else {
            var run = 0
            var found: Int?
            for sector in 2..<occupied.count {
                run = occupied[sector] ? 0 : run + 1
                if run == count {
                    found = sector - count + 1
                    break
                }
            }
            start = found ?? occupied.count
        }
        if start + count > occupied.count {
            occupied.append(contentsOf: repeatElement(false, count: start + count - occupied.count))
        }
        for sector in start..<(start + count) { occupied[sector] = true }
        return start
    }

    package var byteCount: Int { ((occupied.lastIndex(of: true) ?? 1) + 1) * 4096 }
}
