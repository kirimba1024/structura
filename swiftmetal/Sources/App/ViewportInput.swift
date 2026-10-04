import Foundation

struct ViewportInput: Equatable {
    var prefersLook = true
    var active = false
    var rightButtonHeld = false
    var optionHeld = false
    var shiftHeld = false
    var lastEscape: TimeInterval?
    var looking: Bool { active && !optionHeld && (prefersLook || rightButtonHeld) }
    var cursorMode: Bool { !prefersLook && !rightButtonHeld }
    var canSelect: Bool { active && cursorMode }
    var extending: Bool { canSelect && shiftHeld }

    mutating func suspend() {
        active = false
        rightButtonHeld = false
        optionHeld = false
        shiftHeld = false
        lastEscape = nil
    }

    mutating func escape(at time: TimeInterval) -> Bool {
        let repeated = lastEscape.map { time >= $0 && time-$0 <= 0.6 } ?? false
        lastEscape = repeated ? nil : time
        return repeated
    }
}

struct PointerMotion {
    private var startedAt = Double.infinity
    private var first = true
    mutating func begin(at time: Double) { startedAt = time; first = true }
    mutating func accept(_ time: Double,dx: Double,dy: Double) -> Bool {
        guard time > startedAt,dx.isFinite,dy.isFinite else { return false }
        if first { first = false; return false }
        return true
    }
}
