import Foundation

package enum DiagnosticMode: String, Codable, Sendable {
    case off, normal, profile
}

package enum WorkOutcome: Sendable {
    case completed, cancelled, failed
}

package struct WorkDuration: Codable, Sendable {
    package init() {}
    package static let bounds: [Double] = [0.1, 0.25, 0.5, 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192]
    package private(set) var buckets = [Int](repeating: 0, count: bounds.count + 1)
    package private(set) var count = 0
    package private(set) var sumMilliseconds = 0.0
    package private(set) var maximumMilliseconds = 0.0

    package mutating func record(_ milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        var low = 0
        var high = Self.bounds.count
        while low < high {
            let middle = (low + high) / 2
            if milliseconds <= Self.bounds[middle] { high = middle } else { low = middle + 1 }
        }
        buckets[low] += 1
        count += 1
        sumMilliseconds += milliseconds
        maximumMilliseconds = max(maximumMilliseconds, milliseconds)
    }
}

package struct WorkMetrics: Codable, Sendable {
    package let name: String
    package var accepted = 0
    package var started = 0
    package var completed = 0
    package var failed = 0
    package var cancelled = 0
    package var rejected = 0
    package var cancelledWhileWaiting = 0
    package var cancellationRequests = 0
    package var profileSamples = 0
    package var cancellationRelease = WorkDuration()
    package var waitingPeak = 0
    package var queue = WorkDuration()
    package var execution = WorkDuration()
    package init(
        name: String, accepted: Int = 0, started: Int = 0, completed: Int = 0, failed: Int = 0, cancelled: Int = 0, rejected: Int = 0,
        cancelledWhileWaiting: Int = 0, cancellationRequests: Int = 0, profileSamples: Int = 0, cancellationRelease: WorkDuration = WorkDuration(),
        waitingPeak: Int = 0, queue: WorkDuration = WorkDuration(), execution: WorkDuration = WorkDuration()
    ) {
        self.name = name
        self.accepted = accepted
        self.started = started
        self.completed = completed
        self.failed = failed
        self.cancelled = cancelled
        self.rejected = rejected
        self.cancelledWhileWaiting = cancelledWhileWaiting
        self.cancellationRequests = cancellationRequests
        self.profileSamples = profileSamples
        self.cancellationRelease = cancellationRelease
        self.waitingPeak = waitingPeak
        self.queue = queue
        self.execution = execution
    }
}

package struct WorkReport: Codable, Sendable {
    package let mode: DiagnosticMode
    package let running: Int
    package let waiting: Int
    package let categoryLimit: Int
    package let timingSampleDenominator: Int
    package let bucketUpperBoundsMilliseconds: [Double]
    package let profileJobsRemaining: Int
    package let profileActive: Bool
    package let categories: [WorkMetrics]
    package init(
        mode: DiagnosticMode, running: Int, waiting: Int, categoryLimit: Int, timingSampleDenominator: Int, bucketUpperBoundsMilliseconds: [Double],
        profileJobsRemaining: Int, profileActive: Bool, categories: [WorkMetrics]
    ) {
        self.mode = mode
        self.running = running
        self.waiting = waiting
        self.categoryLimit = categoryLimit
        self.timingSampleDenominator = timingSampleDenominator
        self.bucketUpperBoundsMilliseconds = bucketUpperBoundsMilliseconds
        self.profileJobsRemaining = profileJobsRemaining
        self.profileActive = profileActive
        self.categories = categories
    }
}
