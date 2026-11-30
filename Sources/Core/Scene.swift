import Foundation
import simd

struct Planet {
    let name: String
    let radius: Float
    let period: Double
    let eccentricity: Double
    let phase: Double
    let color: SIMD3<Float>
    let diameter: Float
    let moons: [String]
}

final class OrbitScene {
    static let planets: [Planet] = [
        .init(name: "MERCURY", radius: 0.18, period: 87.97, eccentricity: 0.206, phase: 0.5, color: .init(0.70, 0.69, 0.63), diameter: 1.2, moons: []),
        .init(name: "VENUS", radius: 0.30, period: 224.70, eccentricity: 0.007, phase: 2.0, color: .init(0.91, 0.75, 0.43), diameter: 1.8, moons: []),
        .init(name: "EARTH", radius: 0.42, period: 365.26, eccentricity: 0.017, phase: 4.0, color: .init(0.38, 0.71, 0.97), diameter: 2.0, moons: ["MOON"]),
        .init(name: "MARS", radius: 0.54, period: 686.98, eccentricity: 0.093, phase: 5.1, color: .init(0.96, 0.40, 0.26), diameter: 1.6, moons: ["PHOBOS", "DEIMOS"]),
        .init(name: "JUPITER", radius: 0.66, period: 4332.59, eccentricity: 0.049, phase: 1.4, color: .init(0.85, 0.66, 0.45), diameter: 3.6, moons: ["IO", "EUROPA", "GANYMEDE", "CALLISTO"]),
        .init(name: "SATURN", radius: 0.78, period: 10759.22, eccentricity: 0.057, phase: 3.5, color: .init(0.85, 0.77, 0.54), diameter: 3.0, moons: ["MIMAS", "ENCELADUS", "TETHYS", "DIONE", "RHEA", "TITAN"]),
        .init(name: "URANUS", radius: 0.90, period: 30688.5, eccentricity: 0.046, phase: 5.0, color: .init(0.44, 0.83, 0.83), diameter: 2.5, moons: ["MIRANDA", "ARIEL", "UMBRIEL", "TITANIA", "OBERON"]),
        .init(name: "NEPTUNE", radius: 1.02, period: 60182, eccentricity: 0.011, phase: 2.5, color: .init(0.40, 0.50, 0.98), diameter: 2.4, moons: ["TRITON", "NEREID"])
    ]

    private struct GridCell {
        var stamp: UInt32 = 0
        var priority: Int16 = 0
        var glyph: UInt32 = 32
        var color: SIMD4<Float> = .zero
    }
    private var grid = UnsafeMutablePointer<GridCell>.allocate(capacity: 1)
    private var occupied = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private var gridCapacity = 1
    private var occupiedCount = 0
    private var generation: UInt32 = 0

    init() {
        grid.initialize(to: GridCell())
        occupied.initialize(to: 0)
    }
    deinit {
        grid.deinitialize(count: gridCapacity); grid.deallocate()
        occupied.deinitialize(count: gridCapacity); occupied.deallocate()
    }
    private var columns = 0
    private var rows = 0
    private var aspect: Float = 0.6
    private var settings = OrbitSettings()
    private var orbitRadius: Float = -1
    private var orbitPaths: [[SIMD2<Float>]] = []
    private var circles: [Int: [SIMD2<Float>]] = [:]
    private struct SphereKey: Hashable { let radius: Int; let aspect: Int }
    private struct SurfacePoint {
        let x: Int, y: Int
        let nx: Float, ny: Float
    }
    private var sphereCache: [SphereKey: [SurfacePoint]] = [:]
    private let ramp = Array(".,:;-~=+*#%&@".utf8)
    private var bodyPositions = [SIMD2<Float>](repeating: .zero, count: 8)
    private var bodyRadii = [Float](repeating: 0, count: 8)
    private let dim = SIMD3<Float>(0.25, 0.29, 0.30)
    private let gold = SIMD3<Float>(0.90, 0.73, 0.39)
    private let forms = ProceduralForms()
    private var camera = SceneCamera(yaw: 0.35, elevation: 0.52)
    private(set) var saturnAxisOnScreen = SIMD3<Float>.zero
    private(set) var saturnRingNormalOnScreen = SIMD3<Float>.zero
    private(set) var moonOrbitPointCount = 0

    func frame(size: SIMD2<Float>, cell: SIMD2<Float>, time: Double, settings: OrbitSettings) -> [GlyphInstance] {
        let count = prepareFrame(size: size, cell: cell, time: time, settings: settings)
        return Array(unsafeUninitializedCapacity: count) { buffer, initialized in
            if count > 0 { copyFrame(to: buffer.baseAddress!, cell: cell) }
            initialized = count
        }
    }

    @discardableResult
    func prepareFrame(size: SIMD2<Float>, cell: SIMD2<Float>, time: Double, settings: OrbitSettings) -> Int {
        self.settings = settings
        columns = max(1, Int(size.x / cell.x)); rows = max(1, Int(size.y / cell.y))
        aspect = cell.x / cell.y
        let count = columns * rows
        if count > gridCapacity {
            grid.deinitialize(count: gridCapacity); grid.deallocate()
            occupied.deinitialize(count: gridCapacity); occupied.deallocate()
            gridCapacity = max(count, gridCapacity*2)
            grid = .allocate(capacity: gridCapacity); grid.initialize(repeating: GridCell(), count: gridCapacity)
            occupied = .allocate(capacity: gridCapacity); occupied.initialize(repeating: 0, count: gridCapacity)
        }
        generation &+= 1
        if generation == 0 {
            for i in 0..<gridCapacity { grid[i].stamp = 0 }
            generation = 1
        }
        occupiedCount = 0
        moonOrbitPointCount = 0
        if columns < 20 || rows < 16 { return 0 }
        let yaw = Float(settings.rotateCamera ? 0.35 + time*0.065 : 0.35)
        let elevation = Float(settings.rotateCamera ? 0.52 + sin(time*0.055)*0.20 : 0.52)
        camera = SceneCamera(yaw: yaw, elevation: elevation)
        if settings.scene == 0 { system(time: time) }
        else if settings.scene < 4 { closeup(SceneCatalog.planetIndices[settings.scene-1], time: time) }
        else {
            forms.draw(scene: settings.scene, time: Float(time), columns: columns, rows: rows, aspect: aspect,
                       rotate: settings.rotateCamera) { x, y, glyph, color, depth in
                self.put(x, y, glyph, color, priority: depth)
            }
        }
        return occupiedCount
    }

    func copyFrame(to destination: UnsafeMutablePointer<GlyphInstance>, cell: SIMD2<Float>) {
        for j in 0..<occupiedCount {
            let i = occupied[j], value = grid[i]
            destination.advanced(by: j).initialize(to: GlyphInstance(
                position: SIMD2(Float(i % columns)*cell.x, Float(i / columns)*cell.y),
                glyph: value.glyph, color: value.color))
        }
    }

    private func tint(_ color: SIMD3<Float>) -> SIMD4<Float> {
        let luminance = max(color.x, max(color.y, color.z))
        let mapped: SIMD3<Float>
        switch settings.theme {
        case 1: mapped = SIMD3(1, 0.70, 0.28) * luminance
        case 2: mapped = SIMD3(0.38, 0.95, 0.61) * luminance
        default: mapped = color
        }
        return SIMD4(mapped.x, mapped.y, mapped.z, 1)
    }

    @inline(__always)
    private func put(_ x: Int, _ y: Int, _ glyph: UInt8, _ color: SIMD3<Float>, priority: Int16 = 5) {
        guard x >= 1, x < columns - 1, y >= 6, y < rows - 4 else { return }
        store(x, y, glyph, color, priority)
    }
    @inline(__always)
    private func store(_ x: Int, _ y: Int, _ glyph: UInt8, _ color: SIMD3<Float>, _ priority: Int16) {
        guard x >= 0, x < columns, y >= 6, y < rows, glyph != 32 else { return }
        let i = y * columns + x
        if grid[i].stamp != generation {
            grid[i].stamp = generation
            occupied[occupiedCount] = i; occupiedCount += 1
        } else if grid[i].priority > priority { return }
        grid[i].priority = priority
        grid[i].glyph = UInt32(glyph)
        grid[i].color = tint(color)
    }
    private func text(_ string: String, _ x: Int, _ y: Int, _ color: SIMD3<Float>) {
        for (i, ch) in string.utf8.enumerated() { store(x + i, y, ch, color, 100) }
    }
    private func label(_ string: String, near point: SIMD2<Float>, radius: Float, color: SIMD3<Float>) {
        guard settings.showLabels else { return }
        let x = Int(point.x.rounded()), y = Int(point.y.rounded()), r = Int(ceil(radius))
        let candidates = [(x+r+2,y), (x+r+2,y+2), (x-string.count-r-2,y), (x-string.count/2,y+Int(radius*aspect)+2)]
        for candidate in candidates {
            let xx = min(columns - string.count - 2, max(2, candidate.0)), yy = candidate.1
            guard yy >= 6, yy < rows - 4 else { continue }
            let clear = (0..<string.count).allSatisfy { offset in
                let i = yy * columns + xx + offset
                return i >= 0 && i < gridCapacity && (grid[i].stamp != generation || grid[i].priority < 10)
            }
            if clear { text(string, xx, yy, color); return }
        }
    }
    private func circle(_ requested: Int) -> [SIMD2<Float>] {
        let count = max(64, ((requested + 31) / 32) * 32)
        if let existing = circles[count] { return existing }
        let points = (0..<count).map { i -> SIMD2<Float> in
            let angle = Float(i) / Float(count) * .pi * 2
            return SIMD2(cos(angle), sin(angle))
        }
        circles[count] = points
        return points
    }
    private func prepareOrbits(radius: Float) {
        guard radius != orbitRadius else { return }
        orbitRadius = radius
        orbitPaths = Self.planets.map { p in
            let e = Float(p.eccentricity), b = p.radius * sqrt(1-e*e)
            return circle(Int(radius * p.radius * 6)).map { SIMD2(p.radius * ($0.x-e), b * $0.y) }
        }
    }

    private func system(time: Double) {
        let center = SIMD2<Float>(Float(columns)*0.50, Float(rows)*0.52)
        let radius = min(Float(columns)*0.46, Float(rows-12)/(2*aspect*0.69))
        prepareOrbits(radius: radius)
        func project(_ v: SIMD2<Float>) -> SIMD2<Float> {
            camera.project(SIMD3(v.x,0,v.y), center: center, scale: radius, aspect: aspect)
        }
        for (index, p) in Self.planets.enumerated() {
            for v in orbitPaths[index] {
                let pos = project(v)
                let brightness: Float = camera.view(SIMD3(v.x,0,v.y)).z > 0 ? 0.40 : 0.23
                put(Int(pos.x.rounded()), Int(pos.y.rounded()), 46, p.color * brightness, priority: 1)
            }
            let mean = (p.phase + time * 12 / p.period * .pi * 2).truncatingRemainder(dividingBy: .pi * 2)
            var eccentric = mean
            for _ in 0..<4 { eccentric -= (eccentric-p.eccentricity*sin(eccentric)-mean)/(1-p.eccentricity*cos(eccentric)) }
            let e = Float(p.eccentricity)
            let pos = project(SIMD2(p.radius*(Float(cos(eccentric))-e), p.radius*sqrt(1-e*e)*Float(sin(eccentric))))
            let bodyRadius = max(0.9, min(0.8+p.diameter*0.53, radius*0.038))
            if index == 5 { ring(center: pos, radius: bodyRadius*2.05, color: p.color*0.55, front: false) }
            sphere(center: pos, radius: bodyRadius, body: index, phase: Float(time)*0.09)
            if index == 5 { ring(center: pos, radius: bodyRadius*2.05, color: p.color*0.68, front: true) }
            bodyPositions[index] = pos
            bodyRadii[index] = bodyRadius + (index == 5 ? bodyRadius : 0)
        }
        let sunRadius = max(1.5, min(3.2, radius*0.042))
        sphere(center: center, radius: sunRadius, body: 8, phase: Float(time)*0.06)
        label("SUN", near: center, radius: sunRadius, color: gold)
        for (index, p) in Self.planets.enumerated() {
            label(p.name, near: bodyPositions[index], radius: bodyRadii[index], color: p.color)
        }
    }

    private func closeup(_ index: Int, time: Double) {
        let p = Self.planets[index]
        let center = SIMD2<Float>(Float(columns)*0.49, Float(rows)*0.49)
        let radius = min(Float(rows)*0.31, Float(columns)*0.12)
        moons(p, center: center, radius: radius, time: time, drawBodies: false)
        if index == 5 { ring(center: center, radius: radius*2.05, color: p.color*0.48, front: false) }
        sphere(center: center, radius: radius, body: index, phase: Float(time)*0.11)
        if index == 5 { ring(center: center, radius: radius*2.05, color: p.color*0.70, front: true) }
        moons(p, center: center, radius: radius, time: time, drawBodies: true)
        if settings.showLabels {
            text(p.name, max(3, Int(center.x)-p.name.count/2), Int(center.y+radius*aspect)+4, p.color)
        }
    }

    private func plane(_ body: Int) -> BodyPlane {
        BodyPlane(tilt: body == 5 ? 0.466 : body == 2 ? 0.409 : 0.055)
    }

    private func moons(_ planet: Planet, center: SIMD2<Float>, radius: Float, time: Double, drawBodies: Bool) {
        guard !planet.moons.isEmpty else { return }
        let count = planet.moons.count
        let body = planet.name == "SATURN" ? 5 : planet.name == "EARTH" ? 2 : 4
        let orbitalPlane = plane(body)
        let inner: Float = planet.name == "SATURN" ? 2.4 : 1.8
        let projectedY = camera.view(orbitalPlane.equator).y
        let projectedZ = camera.view(orbitalPlane.meridian).y
        let verticalFactor = max(0.15,sqrt(projectedY*projectedY+projectedZ*projectedZ))
        let available = min(Float(columns)*0.44,Float(rows)*0.41/(aspect*verticalFactor))
        let first = radius*inner
        let last = max(first,min(radius*(inner+Float(count-1)*0.65),available))
        for i in 0..<count {
            let a = first+(last-first)*Float(i)/Float(max(1,count-1))
            let angle = Float(time)*(0.10/Float(i+1))+Float(i)*1.71
            if drawBodies {
                let point = orbitalPlane.point(SIMD2(cos(angle),sin(angle)), radius: a)
                let pos = camera.project(point, center: center, scale: 1, aspect: aspect)
                let front = camera.view(point).z > 0
                let overlaps = pow((pos.x-center.x)/radius,2)+pow((pos.y-center.y)/(radius*aspect),2) < 1.1
                if !front && overlaps { continue }
                put(Int(pos.x.rounded()), Int(pos.y.rounded()), 111, dim*2.6, priority: 20)
                label(planet.moons[i], near: pos, radius: 0.7, color: dim*2.0)
            } else {
                let path = circle(Int(a*6))
                moonOrbitPointCount += path.count
                for unit in path {
                    let pos = camera.project(orbitalPlane.point(unit, radius: a), center: center, scale: 1, aspect: aspect)
                    put(Int(pos.x.rounded()), Int(pos.y.rounded()), 46, dim*0.66, priority: 2)
                }
            }
        }
    }

    private func sphere(center: SIMD2<Float>, radius: Float, body: Int, phase: Float) {
        let key = SphereKey(radius: Int((radius*100).rounded()), aspect: Int((aspect*1000).rounded()))
        let points: [SurfacePoint]
        if let cached = sphereCache[key] { points = cached }
        else {
            var generated: [SurfacePoint] = []
            let r = max(1, Int(ceil(radius)))
            for yy in -r...r {
                for xx in -r...r {
                    let nx = Float(xx)/max(0.8,radius), ny = Float(yy)/max(0.8,radius*aspect)
                    if nx*nx+ny*ny < 1 { generated.append(SurfacePoint(x: xx, y: yy, nx: nx, ny: ny)) }
                }
            }
            if sphereCache.count >= 32 { sphereCache.removeAll(keepingCapacity: true) }
            sphereCache[key] = generated; points = generated
        }
        let bodyPlane = plane(body)
        let axis = camera.view(bodyPlane.axis), equator = camera.view(bodyPlane.equator)
        let meridian = camera.view(bodyPlane.meridian)
        if body == 5 { saturnAxisOnScreen = axis }
        let flatten: Float = body == 5 ? 0.90 : body == 4 ? 0.94 : 1
        let k = 1/(flatten*flatten)-1
        let a = 1+k*axis.z*axis.z
        let cx = Int(center.x.rounded()), cy = Int(center.y.rounded())
        for point in points {
            let dotXY = point.nx*axis.x+point.ny*axis.y
            let b = 2*k*dotXY*axis.z
            let c = point.nx*point.nx+point.ny*point.ny+k*dotXY*dotXY-1
            let discriminant = b*b-4*a*c
            guard discriminant > 0 else { continue }
            let v = SIMD3(point.nx, point.ny, (-b+sqrt(discriminant))/(2*a))
            let normal = simd_normalize(v+axis*(k*simd_dot(v,axis)))
            let longitude = atan2(simd_dot(v,equator),simd_dot(v,meridian))+phase
            let latitude = asin(min(1,max(-1,simd_dot(v,axis)/flatten)))
            let u = Int((longitude/(2*Float.pi)+0.5)*Float(SurfaceMaps.width))
            let vv = Int((latitude/Float.pi+0.5)*Float(SurfaceMaps.height-1))
            let material = SurfaceMaps.sample(body, u: u, v: vv)
            let illumination = max(0.04, simd_dot(normal,SIMD3(-0.52,-0.24,0.83)))
            let brightness = max(material.x,max(material.y,material.z))
            let density = min(0.999,max(0,illumination*(0.55+brightness*0.45)))
            let light = body == 8 ? 0.78+illumination*0.22 : 0.14+illumination*0.88
            put(cx+point.x, cy+point.y, ramp[Int(density*Float(ramp.count))], material*light, priority: 10)
        }
    }

    private func ring(center: SIMD2<Float>, radius: Float, color: SIMD3<Float>, front: Bool) {
        let orbitalPlane = plane(5)
        saturnRingNormalOnScreen = camera.view(orbitalPlane.axis)
        for band in 0..<8 {
            let r = radius*(0.68+Float(band)*0.044)
            for unit in circle(Int(r*8)) {
                let point = orbitalPlane.point(unit, radius: r)
                if (camera.view(point).z > 0) != front { continue }
                let pos = camera.project(point, center: center, scale: 1, aspect: aspect)
                let brightness: Float = band == 4 ? 0.20 : 0.72+Float(band%3)*0.13
                put(Int(pos.x.rounded()), Int(pos.y.rounded()), band%2 == 0 ? 46 : 58, color*brightness, priority: front ? 15 : 3)
            }
        }
    }
}
