import WorldModel
import Foundation
import simd

package enum EntityLook {
    package static func direction(yaw: Double,pitch: Double) -> SIMD3<Double> {
        let y = yaw*Double.pi/180,p = pitch*Double.pi/180
        return SIMD3(-sin(y)*cos(p),-sin(p),cos(y)*cos(p))
    }
    package static func angles(from origin: SIMD3<Double>,to point: SIMD3<Double>,yaw: Double) -> SIMD2<Double>? {
        let delta = point-origin,length = simd_length(delta)
        guard length.isFinite,length > 0.05 else { return nil }
        let horizontal = hypot(delta.x,delta.z)
        return SIMD2(horizontal > 0.0001 ? atan2(-delta.x,delta.z)*180/Double.pi : yaw,atan2(-delta.y,horizontal)*180/Double.pi)
    }

    package static func aim(from body: SIMD3<Double>,head: SIMD3<Double>,to point: SIMD3<Double>,yaw: Double) -> SIMD2<Double>? {
        let delta = point-body,radius = hypot(delta.x,delta.z),angle = yaw*Double.pi/180
        let offset = head-body,lateral = offset.x*cos(angle)+offset.z*sin(angle)
        guard radius.isFinite else { return nil }
        if radius <= abs(lateral)+0.0001 {
            let forward = simd_dot(offset,direction(yaw: yaw,pitch: 0))
            guard radius < 0.0001,abs(lateral) < 0.0001,forward <= 0 else { return nil }
            return angles(from: head,to: point,yaw: yaw)
        }
        let next = atan2(-delta.x,delta.z)+asin(lateral/radius),turn = next-angle,c = cos(turn),s = sin(turn)
        let origin = body+SIMD3(c*offset.x-s*offset.z,offset.y,s*offset.x+c*offset.z)
        guard simd_dot(point-origin,direction(yaw: next*180/Double.pi,pitch: 0)) >= 0 else { return nil }
        guard let pitch = angles(from: origin,to: point,yaw: next*180/Double.pi)?.y else { return nil }
        return SIMD2(atan2(sin(next),cos(next))*180/Double.pi,pitch)
    }

    package static func aim(from body: SIMD3<Double>,head: SIMD3<Double>,forward: SIMD3<Double>,pitchAxis: SIMD3<Double>,
                            to point: SIMD3<Double>,yaw: Double,pitch: Double,range: ClosedRange<Double>) -> SIMD2<Double>? {
        let angle = yaw*Double.pi/180,delta = point-body
        func turn(_ v: SIMD3<Double>,_ angle: Double) -> SIMD3<Double> {
            let c = cos(angle),s = sin(angle)
            return SIMD3(c*v.x-s*v.z,v.y,s*v.x+c*v.z)
        }
        let offset = turn(head-body,-angle),front = simd_normalize(turn(forward,-angle)),axis = simd_normalize(turn(pitchAxis,-angle))
        let side = simd_cross(axis,front)
        guard simd_length(delta).isFinite,yaw.isFinite,pitch.isFinite,simd_length(side) > 0.999 else { return nil }
        let a = axis.x*delta.x+axis.z*delta.z,b = axis.x*delta.z-axis.z*delta.x
        let radius = hypot(a,b),distance = simd_dot(offset,axis)-axis.y*delta.y
        var turns = [angle]
        if radius < 1e-9 {
            guard abs(distance) < 1e-6 else { return nil }
            if hypot(axis.x,axis.z) < 1e-9 {
                for value in [max(range.lowerBound,min(range.upperBound,pitch)),range.lowerBound,range.upperBound] {
                    let p = value*Double.pi/180,direction = front*cos(p)+side*sin(p)
                    let facing = atan2(-direction.x,direction.z)*180/Double.pi
                    if let result = aim(from: body,head: body+offset,to: point,yaw: facing) { turns.append((result.x-facing)*Double.pi/180) }
                }
            }
        } else {
            guard abs(distance) <= radius+1e-6 else { return nil }
            let center = atan2(b,a),spread = acos(max(-1,min(1,distance/radius)))
            turns = [center-spread,center+spread]
        }
        var result: SIMD2<Double>?,bestTurn = Double.infinity
        for next in turns {
            let target = turn(delta,-next)-offset,length = simd_length(target)
            guard length.isFinite,length > 0.05 else { continue }
            let value = atan2(simd_dot(target,side),simd_dot(target,front))*180/Double.pi
            guard value >= range.lowerBound-1e-5,value <= range.upperBound+1e-5 else { continue }
            let change = abs(atan2(sin(next-angle),cos(next-angle)))
            if change < bestTurn {
                bestTurn = change
                result = SIMD2(atan2(sin(next),cos(next))*180/Double.pi,max(range.lowerBound,min(range.upperBound,value)))
            }
        }
        return result
    }
}
