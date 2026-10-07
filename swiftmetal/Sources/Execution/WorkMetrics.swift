import Foundation

enum DiagnosticMode: String, Codable, Sendable {
    case off, normal, profile
}

enum WorkOutcome: Sendable {
    case completed, cancelled, failed
}

struct WorkDuration: Codable, Sendable {
    static let bounds: [Double] = [0.1,0.25,0.5,1,2,4,8,16,32,64,128,256,512,1024,2048,4096,8192]
    private(set) var buckets = [Int](repeating: 0,count: bounds.count+1)
    private(set) var count = 0
    private(set) var sumMilliseconds = 0.0
    private(set) var maximumMilliseconds = 0.0

    mutating func record(_ milliseconds: Double) {
        guard milliseconds.isFinite,milliseconds >= 0 else { return }
        var low = 0,high = Self.bounds.count
        while low < high {
            let middle = (low+high)/2
            if milliseconds <= Self.bounds[middle] { high = middle }
            else { low = middle+1 }
        }
        buckets[low] += 1; count += 1
        sumMilliseconds += milliseconds
        maximumMilliseconds = max(maximumMilliseconds,milliseconds)
    }
}

struct WorkMetrics: Codable, Sendable {
    let name: String
    var accepted = 0
    var started = 0
    var completed = 0
    var failed = 0
    var cancelled = 0
    var rejected = 0
    var cancelledWhileWaiting = 0
    var cancellationRequests = 0
    var profileSamples = 0
    var cancellationRelease = WorkDuration()
    var waitingPeak = 0
    var queue = WorkDuration()
    var execution = WorkDuration()
}

struct WorkReport: Codable, Sendable {
    let mode: DiagnosticMode
    let running: Int
    let waiting: Int
    let categoryLimit: Int
    let timingSampleDenominator: Int
    let bucketUpperBoundsMilliseconds: [Double]
    let profileJobsRemaining: Int
    let profileActive: Bool
    let categories: [WorkMetrics]
}
