import Foundation

package enum BlockAxis: String, CaseIterable, Sendable {
    case x = "X", y = "Y", z = "Z"
    package var index: Int { self == .x ? 0 : self == .y ? 1 : 2 }
}
