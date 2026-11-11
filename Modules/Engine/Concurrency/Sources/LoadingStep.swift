import Foundation

package struct LoadingStep: Sendable {
    package let title: String
    package var completed: Int = 0
    package var total: Int? = nil
    package var fraction: Double? { total.flatMap { $0 > 0 ? min(1, max(0, Double(completed) / Double($0))) : nil } }
    package init(title: String, completed: Int = 0, total: Int? = nil) {
        self.title = title
        self.completed = completed
        self.total = total
    }
}
