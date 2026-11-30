import simd

/// One orthographic camera for bodies, equatorial rings and satellite trajectories.
struct SceneCamera {
    let right: SIMD3<Float>
    let down: SIMD3<Float>
    let forward: SIMD3<Float>

    init(yaw: Float, elevation: Float) {
        let c = cos(yaw), s = sin(yaw), ce = cos(elevation), se = sin(elevation)
        right = SIMD3(c, 0, -s)
        down = SIMD3(s*se, -ce, c*se)
        forward = SIMD3(s*ce, se, c*ce)
    }
    func view(_ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(simd_dot(p,right), simd_dot(p,down), simd_dot(p,forward))
    }
    func project(_ p: SIMD3<Float>, center: SIMD2<Float>, scale: Float, aspect: Float) -> SIMD2<Float> {
        let v = view(p)
        return center + SIMD2(v.x*scale, v.y*scale*aspect)
    }
}

struct BodyPlane {
    let axis: SIMD3<Float>
    let equator: SIMD3<Float>
    let meridian = SIMD3<Float>(0,0,1)
    init(tilt: Float) {
        axis = SIMD3(sin(tilt), cos(tilt), 0)
        equator = SIMD3(cos(tilt), -sin(tilt), 0)
    }
    func point(_ unit: SIMD2<Float>, radius: Float) -> SIMD3<Float> {
        (equator*unit.x + meridian*unit.y)*radius
    }
}
