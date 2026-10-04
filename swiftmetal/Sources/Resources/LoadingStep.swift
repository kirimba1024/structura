import Foundation

struct LoadingStep: Sendable {
    let title: String
    var completed: Int = 0
    var total: Int? = nil
    var fraction: Double? { total.flatMap { $0 > 0 ? min(1,max(0,Double(completed)/Double($0))) : nil } }
}
