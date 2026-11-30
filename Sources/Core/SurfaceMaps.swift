import Foundation
import simd

/// Small procedural material maps, generated once. The frame loop only looks up texels.
enum SurfaceMaps {
    static let width = 192
    static let height = 96
    static let maps: [[SIMD3<Float>]] = (0..<9).map(make)

    static func sample(_ body: Int, u: Int, v: Int) -> SIMD3<Float> {
        maps[body][min(height - 1, max(0, v)) * width + ((u % width) + width) % width]
    }

    private static func inside(_ x: Float, _ y: Float, _ polygon: [SIMD2<Float>]) -> Bool {
        var contained = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { contained.toggle() }
            j = i
        }
        return contained
    }

    private static let continents: [[SIMD2<Float>]] = [
        [SIMD2(-2.8,0.9),SIMD2(-2.1,1.20),SIMD2(-0.95,0.82),SIMD2(-1.35,0.30),SIMD2(-1.8,0.20),SIMD2(-2.4,0.5)],
        [SIMD2(-1.43,0.24),SIMD2(-0.7,-0.06),SIMD2(-0.87,-0.56),SIMD2(-1.15,-1.0),SIMD2(-1.47,-0.35)],
        [SIMD2(-0.18,0.72),SIMD2(0.4,1.05),SIMD2(1.9,0.95),SIMD2(2.65,0.25),SIMD2(1.8,0.0),SIMD2(1.0,0.4),SIMD2(0.5,0.55),SIMD2(0.32,0.2)],
        [SIMD2(-0.33,0.52),SIMD2(0.58,0.55),SIMD2(0.90,0.08),SIMD2(0.36,-0.65),SIMD2(-0.10,-0.28)],
        [SIMD2(2.0,-0.36),SIMD2(2.62,-0.31),SIMD2(2.72,-0.65),SIMD2(2.05,-0.72)],
        [SIMD2(-0.8,1.05),SIMD2(-0.35,1.1),SIMD2(-0.4,1.38),SIMD2(-0.8,1.3)]
    ]

    private static func make(_ body: Int) -> [SIMD3<Float>] {
        var result = [SIMD3<Float>](); result.reserveCapacity(width * height)
        for y in 0..<height {
            let latitude = (Float(y) / Float(height - 1) - 0.5) * .pi
            for x in 0..<width {
                let longitude = (Float(x) / Float(width) - 0.5) * .pi * 2
                let n = sin(longitude * 7 + sin(latitude * 5)) * cos(latitude * 11 + longitude * 2)
                let fine = sin(longitude * 31 + latitude * 13) * cos(latitude * 37 - longitude * 9)
                var color: SIMD3<Float>
                switch body {
                case 0, 3:
                    color = body == 0 ? SIMD3(0.64,0.63,0.58) : SIMD3(0.82,0.38,0.22)
                    color *= 0.76 + 0.16 * n + 0.08 * fine
                    for i in 0..<17 {
                        let cx = sin(Float(i * 17 + 2)) * .pi, cy = cos(Float(i * 13 + 5)) * 1.2
                        let dx = min(abs(longitude - cx), .pi * 2 - abs(longitude - cx))
                        let dy = latitude - cy, r = 0.06 + Float(i % 4) * 0.025
                        let d = sqrt(dx * dx * 0.55 + dy * dy)
                        if d < r { color *= d > r * 0.74 ? 1.35 : 0.56 + 0.20 * d / r }
                    }
                    if body == 3, abs(latitude) > 1.25 { color = SIMD3(0.86,0.80,0.70) }
                case 1:
                    let cloud = 0.5 + 0.5 * sin(latitude * 17 + sin(longitude * 3 + n * 0.8))
                    color = SIMD3(0.88,0.71,0.43) * (0.65 + cloud * 0.35)
                case 2:
                    let land = continents.contains { inside(longitude + n * 0.045, latitude, $0) }
                    color = land ? SIMD3(0.34,0.55,0.29) * (0.75 + 0.2 * n) : SIMD3(0.12,0.37,0.67)
                    if land, abs(latitude) < 0.55, n > 0.25 { color = SIMD3(0.65,0.57,0.32) }
                    let cloud = sin(longitude * 6 + latitude * 12 + n) * cos(latitude * 13 - longitude * 4)
                    if cloud > 0.63 { color = color * 0.25 + SIMD3(repeating: 0.70) }
                    if abs(latitude) > 1.28 { color = SIMD3(0.84,0.89,0.90) }
                case 4:
                    let band = sin(latitude * 30 + sin(longitude * 4 + latitude * 9) * 0.55)
                    color = band > 0 ? SIMD3(0.87,0.75,0.58) : SIMD3(0.60,0.41,0.27)
                    color *= 0.84 + 0.10 * n + 0.06 * fine
                    let spot = pow((longitude - 1.05) / 0.39, 2) + pow((latitude + 0.34) / 0.15, 2)
                    if spot < 1 { color = SIMD3(0.78,0.32,0.20) * (0.66 + spot * 0.3) }
                case 5:
                    let band = sin(latitude * 25 + n * 0.3)
                    color = SIMD3(0.89,0.79,0.55) * (0.76 + 0.15 * band + 0.05 * fine)
                    if latitude < -1.05 { color *= 0.72 }
                case 6:
                    color = SIMD3(0.44,0.77,0.78) * (0.85 + 0.06 * sin(latitude * 16 + n) + 0.02 * fine)
                    if latitude > 1.08 { color = SIMD3(0.67,0.85,0.83) }
                case 7:
                    color = SIMD3(0.25,0.43,0.87) * (0.76 + 0.16 * sin(latitude * 19 + n))
                    if pow((longitude + 0.5) / 0.33, 2) + pow((latitude - 0.23) / 0.13, 2) < 1 { color *= 0.45 }
                default:
                    color = SIMD3(1.0,0.72,0.29) * (0.78 + 0.12 * n + 0.10 * fine)
                }
                result.append(color)
            }
        }
        return result
    }
}
