import simd
import Foundation

/// Cached geometric samples, never photographs, video frames or a bitmap backdrop.
final class ProceduralForms {
    struct Point {
        var p: SIMD3<Float>
        var n: SIMD3<Float>
        var value: Float = 1
        var part: Int = 0
        var wave = SIMD2<Float>.zero
    }
    private static var cache: [Int: [Point]] = [:]
    private let ramp = Array(".,:;i1tfLCG08@".utf8)
    typealias Plot = (Int, Int, UInt8, SIMD3<Float>, Int16) -> Void

    func draw(scene: Int, time: Float, columns: Int, rows: Int, aspect: Float, rotate: Bool, plot: Plot) {
        if scene == 5 { coordinates(time: time, columns: columns, rows: rows, plot: plot); return }
        let points: [Point]
        if let existing = Self.cache[scene] { points = existing }
        else {
            let generated: [Point]
            switch scene {
            case 4: generated = shark()
            case 6: generated = hand()
            case 7: generated = face()
            default:
                var combined = face().map { point -> Point in
                    var p = point; p.p.x -= 0.34; p.p.y += 0.18; p.p *= 0.90; return p
                }
                combined += hand().map { point -> Point in
                    var p = point
                    let x = p.p.x, y = p.p.y
                    p.p = SIMD3(x*0.57-y*0.34+0.95, x*0.34+y*0.57-0.52, p.p.z*0.6+0.48)
                    p.part += 20; return p
                }
                generated = combined
            }
            Self.cache[scene] = generated; points = generated
        }
        let camera = SceneCamera(yaw: rotate ? 0.18+sin(time*0.16)*0.44 : 0.22,
                                 elevation: rotate ? 0.07+sin(time*0.11)*0.14 : 0.08)
        let center = SIMD2<Float>(Float(columns)*0.5, Float(rows)*0.52)
        let scale: Float = scene == 4
            ? min(Float(columns)*0.20, Float(rows-14)/aspect*0.45)
            : min(Float(columns)*0.29, Float(rows-14)/aspect*0.31)
        let base: SIMD3<Float> = scene == 4 ? SIMD3(0.54,0.83,0.91) : scene == 7 ? SIMD3(0.46,1,0.57) : SIMD3(0.91,0.94,0.94)
        // Joint transforms are shared by all the samples in a finger.
        let bends = (0..<5).map { Float(0.07)+sin(time*0.66+Float($0)*0.50)*0.065 }
        let bendC = bends.map(cos), bendS = bends.map(sin)
        let sway = sin(time*0.34)*0.055
        let swimS = sin(time*1.45), swimC = cos(time*1.45)
        for sample in points {
            var p = sample.p, n = sample.n
            if scene == 4 {
                let tail = max(0, -p.x-0.30)
                p.z += (swimS*sample.wave.y+swimC*sample.wave.x)*tail*0.18
                p.y += sin(time*0.42)*0.10
            } else if scene == 6, sample.part > 0, sample.part <= 5 {
                let i = sample.part-1, pivot: Float = 0.20
                let y = p.y-pivot, z = p.z
                p.y = pivot+y*bendC[i]-z*bendS[i]; p.z = y*bendS[i]+z*bendC[i]
                let ny = n.y; n.y = ny*bendC[i]-n.z*bendS[i]; n.z = ny*bendS[i]+n.z*bendC[i]
            } else if scene == 8, sample.part >= 20 {
                p.x -= sway; p.z += sway*0.8
            }
            let v = camera.view(p), normal = camera.view(n)
            guard normal.z > -0.12 else { continue }
            let light = max(0.03, simd_dot(normal,SIMD3(-0.36,-0.40,0.84)))
            let density = min(0.999, max(0.015, (0.12+light*0.82)*sample.value))
            let color = base*(0.17+light*0.83)*sample.value
            let pos = center+SIMD2(v.x*scale,v.y*scale*aspect)
            let depth = Int16(clamping: Int((v.z+4)*2000))
            plot(Int(pos.x.rounded()),Int(pos.y.rounded()),ramp[Int(density*Float(ramp.count))],color,depth)
        }
    }

    private func ellipsoid(center: SIMD3<Float>, size: SIMD3<Float>, lat: Int = 32, lon: Int = 72,
                           part: Int = 0, value: Float = 1) -> [Point] {
        var result: [Point] = []; result.reserveCapacity(lat*lon)
        for y in 1..<lat {
            let latitude = Float(y)/Float(lat)*Float.pi
            for x in 0..<lon {
                let angle = Float(x)/Float(lon)*2*Float.pi
                let unit = SIMD3(sin(latitude)*cos(angle),cos(latitude),sin(latitude)*sin(angle))
                result.append(Point(p: center+unit*size,n: simd_normalize(unit/size),value: value,part: part))
            }
        }
        return result
    }

    private func fin(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, steps: Int = 32) -> [Point] {
        let normal = simd_normalize(simd_cross(b-a,c-a))
        var result: [Point] = []
        for i in 0...steps {
            for j in 0...(steps-i) {
                let p = a+(b-a)*(Float(i)/Float(steps))+(c-a)*(Float(j)/Float(steps))
                result.append(Point(p: p,n: normal,value: 0.85))
                result.append(Point(p: p+normal*0.015,n: -normal,value: 0.82))
            }
        }
        return result
    }

    private func shark() -> [Point] {
        var result: [Point] = []
        for i in 0...180 {
            let x = -1.55+Float(i)/180*3.22
            let unit = (x+1.55)/3.22
            let girth = pow(max(0,sin(unit*Float.pi)),0.70)
            for j in 0..<96 {
                let a = Float(j)/96*2*Float.pi
                let y = cos(a)*0.34*girth, z = sin(a)*0.40*girth
                var value: Float = y < -0.08 ? 1 : 0.68
                if x > 0.85 && x < 1.13 && y > 0.02 && y < 0.15 && abs(z) > 0.17 { value = 0.10 }
                if x > 0.26 && x < 0.65 && y < 0.15 && y > -0.10 && abs(z) > 0.28 {
                    if Int((x-0.26)*70)%5 < 2 { value *= 0.38 }
                }
                result.append(Point(p: SIMD3(x,y,z),n: simd_normalize(SIMD3((unit-0.5)*0.3,cos(a),sin(a))),value: value,
                                    wave: SIMD2(sin(x*1.9),cos(x*1.9))))
            }
        }
        result += fin(SIMD3(-0.45,0.22,0),SIMD3(-0.30,1.00,0),SIMD3(0.45,0.27,0))
        result += fin(SIMD3(-1.35,0,0),SIMD3(-2.00,0.82,0),SIMD3(-1.75,-0.64,0))
        for side: Float in [-1,1] {
            result += fin(SIMD3(0.55,-0.14,0.18*side),SIMD3(-0.40,-0.40,0.95*side),SIMD3(-0.10,-0.21,0.22*side))
        }
        for i in result.indices where result[i].wave == .zero {
            let x = result[i].p.x
            result[i].wave = SIMD2(sin(x*1.9),cos(x*1.9))
        }
        return result
    }

    private func hand() -> [Point] {
        var result = ellipsoid(center: SIMD3(0,-0.14,0),size: SIMD3(0.47,0.60,0.17),lat: 56,lon: 100)
        result += ellipsoid(center: SIMD3(-0.02,-0.90,-0.025),size: SIMD3(0.27,0.48,0.14),lat: 36,lon: 56)
        let fingers: [(Float,Float,Float,Float)] = [(-0.34,0.43,0.61,-0.11),(-0.12,0.51,0.83,-0.025),(0.12,0.50,0.77,0.055),(0.34,0.38,0.59,0.15)]
        for (i,f) in fingers.enumerated() {
            let finger = ellipsoid(center: SIMD3(f.0,f.1+f.2*0.5,0),size: SIMD3(i == 3 ? 0.082 : 0.097,f.2*0.56,0.11),lat: 52,lon: 48,part: i+1)
            result += finger.map { point in
                var p=point; p.p.x += (p.p.y-f.1)*f.3
                // Creases and small changes of tone make the fingers read as articulated forms.
                let crease = abs((p.p.y-f.1)/f.2-0.50)
                if crease < 0.018 && p.p.z > 0.02 { p.value = 0.43 }
                return p
            }
        }
        result += ellipsoid(center: SIMD3(-0.55,-0.07,0.035),size: SIMD3(0.13,0.38,0.13),lat: 48,lon: 48,part: 5).map { point in
            var p=point; let y=p.p.y+0.07; p.p.x -= y*0.67; return p
        }
        return result
    }

    private func faceHeight(_ x: Float, _ y: Float) -> Float? {
        let jaw = y < -0.32 ? 1+(y+0.32)*0.29 : 1
        let width: Float = 0.68*jaw
        let d = (x/width)*(x/width)+(y/1.02)*(y/1.02)
        guard d < 1 else { return nil }
        func g(_ cx: Float,_ cy: Float,_ sx: Float,_ sy: Float)->Float {
            let a=(x-cx)/sx,b=(y-cy)/sy; return exp(-(a*a+b*b)*1.5)
        }
        return sqrt(1-d)*0.60
            + g(0,-0.03,0.12,0.32)*0.30 + g(0,-0.14,0.17,0.11)*0.17
            - (g(-0.27,0.17,0.19,0.115)+g(0.27,0.17,0.19,0.115))*0.15
            + (g(-0.27,0.32,0.22,0.08)+g(0.27,0.32,0.22,0.08))*0.07
            + (g(-0.36,-0.13,0.24,0.26)+g(0.36,-0.13,0.24,0.26))*0.06
            + g(0,-0.36,0.28,0.07)*0.09 - g(0,-0.39,0.25,0.022)*0.09
            + g(0,-0.65,0.30,0.18)*0.07
    }

    private func face() -> [Point] {
        var result: [Point] = []
        for iy in 0...150 {
            let y = -1.01+Float(iy)/150*2.02
            for ix in 0...104 {
                let x = -0.68+Float(ix)/104*1.36
                guard let z = faceHeight(x,y) else { continue }
                let dzx=((faceHeight(x+0.004,y) ?? z)-(faceHeight(x-0.004,y) ?? z))/0.008
                let dzy=((faceHeight(x,y+0.004) ?? z)-(faceHeight(x,y-0.004) ?? z))/0.008
                var value: Float = 1
                let eye = min(pow((x-0.27)/0.145,2)+pow((y-0.17)/0.042,2),pow((x+0.27)/0.145,2)+pow((y-0.17)/0.042,2))
                if eye < 1 { value = 0.16+eye*0.25 }
                if abs(x)<0.23 && abs(y+0.39)<0.013 { value = 0.23 }
                result.append(Point(p: SIMD3(x,y,z),n: simd_normalize(SIMD3(-dzx,-dzy,1)),value: value))
            }
        }
        result += ellipsoid(center: SIMD3(0,0,-0.02),size: SIMD3(0.65,0.97,0.49),lat: 48,lon: 80,value: 0.57).filter { $0.p.z < 0 }
        result += ellipsoid(center: SIMD3(0,-1.10,-0.08),size: SIMD3(0.25,0.32,0.24),lat: 24,lon: 40,value: 0.6)
        return result
    }

    private func coordinates(time: Float, columns: Int, rows: Int, plot: Plot) {
        let gray = SIMD3<Float>(0.58,0.76,0.79), orange = SIMD3<Float>(1,0.43,0.12)
        for y in stride(from: 7,to: rows-5,by: 3) {
            for x in stride(from: 3,to: columns-3,by: 3) { plot(x,y,46,gray*0.12,0) }
        }
        let axis = Int(Float(columns)*(0.50+sin(time*0.13)*0.12))
        for y in 7..<(rows-5) { plot(axis,y,124,orange*(0.45+0.15*sin(Float(y)*0.13+time)),2) }
        for i in 0..<3 {
            let y = Int(Float(rows)*(0.22+Float(i)*0.27)+sin(time*0.22+Float(i))*3)
            for x in 3..<(columns-3) {
                if x%2 == 0 { plot(x,y,45,orange*0.27,1) }
            }
            plot(axis,y,43,orange,3)
        }
        for i in 0..<12 {
            let f=Float(i)
            let cx=Float(columns)*(0.16+0.68*(0.5+0.5*sin(f*2.37+time*0.17)))
            let cy=Float(rows)*(0.20+0.60*(0.5+0.5*cos(f*1.61+time*0.23)))
            let rx=max(3,Float(columns)*0.026), ry=max(2,Float(rows)*0.038)
            for y in max(6,Int(cy-ry*1.6))...min(rows-5,Int(cy+ry*1.6)) {
                for x in max(1,Int(cx-rx*1.6))...min(columns-2,Int(cx+rx*1.6)) {
                    let dx=(Float(x)-cx)/rx,dy=(Float(y)-cy)/ry
                    let field=1-(dx*dx+dy*dy)*0.45
                    if field > 0 {
                        let v=min(0.999,field)
                        plot(x,y,ramp[Int(v*Float(ramp.count))],gray*(0.25+v*0.65),5)
                    }
                }
            }
        }
    }
}
