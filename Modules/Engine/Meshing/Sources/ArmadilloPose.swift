import WorldModel

package enum ArmadilloPose {
    private enum State: String {
        case idle, rolling, scared, unrolling
        var closed: Bool { self == .scared || self == .unrolling }
    }

    package static func active(_ data: NBT) -> Bool { data["id"]?.text == "minecraft:armadillo" }
    private static func state(_ data: NBT) -> State { State(rawValue: data["state"]?.text ?? "") ?? .idle }

    package static func visible(_ name: String,data: NBT) -> Bool {
        guard active(data) else { return true }
        let closed = state(data).closed
        if name == "cube" { return closed }
        return !closed || !["left_hind_leg","right_hind_leg","tail"].contains(name)
    }

    package static func drawsCubes(_ name: String,data: NBT) -> Bool {
        !(active(data) && state(data).closed && name == "body")
    }

    package static func transform(_ original: [Float],name: String,data: NBT,inverted: Bool) -> [Float] {
        guard active(data),original.count == 9 else { return original }
        let state = state(data)
        var t = original
        if state.closed {
            switch name {
            case "head":
                t[1] = state == .unrolling ? -3 : -2.1
                t[2] = state == .unrolling ? -6 : -5.8
                t[3] = state == .unrolling ? -0.87266463 : -1.2217305
            case "left_front_leg","right_front_leg":
                t[0] = name == "left_front_leg" ? 3 : -3
                t[1] = state == .unrolling ? 19 : 18
                t[2] = state == .unrolling ? -2 : 0
                t[3] = -1.5707964
            case "left_hind_leg","right_hind_leg": t[1] = 18;t[2] = 2
            default: break
            }
        } else if name == "head" {
            let pitch = (data["Rotation"]?.items.dropFirst().first?.number ?? 0) * (inverted ? -1 : 1)
            if pitch.isFinite { t[3] = Float(max(-22.5,min(25,pitch))) * 0.017453292 }
        } else if state == .rolling,name == "cube" { t[1] = 21 }
        return t
    }
}
