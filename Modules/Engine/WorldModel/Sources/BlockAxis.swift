import Foundation

package enum BlockAxis: String, CaseIterable, Sendable {
    package static let all = Set(allCases)
    case x = "X"
    case y = "Y"
    case z = "Z"
    package var index: Int { self == .x ? 0 : self == .y ? 1 : 2 }
}
