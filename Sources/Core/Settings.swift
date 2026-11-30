import AppKit

struct OrbitSettings: Codable, Equatable {
    var scene = 0
    // The renderer owns cadence; animation speed is independent of frame rate.
    var fps: Int { 15 }
    var cellSize: Float = 12
    var speed: Double = 1
    var rotateCamera = true
    var showLabels = true
    var theme = 0
    var paused = false

    // Bound all persisted values, including values written by older builds.
    var validated: OrbitSettings {
        var s = self
        s.scene = min(8, max(0, s.scene))
        s.cellSize = s.cellSize.isFinite ? min(20, max(8, s.cellSize)) : 12
        s.speed = s.speed.isFinite ? min(4, max(0.25, s.speed)) : 1
        s.theme = min(2, max(0, s.theme))
        return s
    }
}

enum SettingsStore {
    static let key = "glph.settings.v1"
    static let defaults = UserDefaults(suiteName: "local.glph.shared")!

    static func load() -> OrbitSettings {
        if let data = defaults.data(forKey: key), let settings = try? JSONDecoder().decode(OrbitSettings.self, from: data) {
            return settings.validated
        }
        // Carry over the relevant preferences without reinterpreting old planet indices.
        let legacy = UserDefaults(suiteName: "local.orbiterm.shared")!
        var settings = OrbitSettings()
        if let data = legacy.data(forKey: "orbit.settings.v1"),
           let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            settings.scene = [0: 0, 3: 1, 5: 2, 6: 3][values["scene"] as? Int ?? 0] ?? 0
            settings.cellSize = (values["cellSize"] as? NSNumber)?.floatValue ?? 12
            settings.rotateCamera = values["rotateCamera"] as? Bool ?? true
            settings.showLabels = values["showLabels"] as? Bool ?? true
            settings.theme = values["theme"] as? Int ?? 0
        }
        save(settings)
        return settings.validated
    }

    static func save(_ settings: OrbitSettings) {
        if let data = try? JSONEncoder().encode(settings.validated) {
            defaults.set(data, forKey: key)
        }
    }
}

enum SceneCatalog {
    static let titles = ["Солнечная система", "Земля", "Юпитер", "Сатурн", "Акула", "Координаты", "Рука", "Портрет", "Прикосновение"]
    static let descriptions = [
        "Восемь планет · Общая орбитальная плоскость",
        "Земля и Луна · Облака, материки и полярные льды",
        "Юпитер · Полосы атмосферы и четыре спутника",
        "Сатурн · Кольца, наклон оси и шесть спутников",
        "Плавное движение · Объёмная форма из символов",
        "Поток на координатной сетке · Свет только в символах",
        "Жест и движение пальцев · Процедурная геометрия",
        "Скульптурный портрет · Фосфорные символы",
        "Лицо и рука · Движение навстречу"
    ]
    static let planetIndices = [2, 4, 5]
}

struct AnimationClock {
    private var previous: Double?
    private(set) var elapsed: Double = 0
    mutating func reset() { previous = nil }
    mutating func tick(now: Double, speed: Double, paused: Bool) -> Double {
        if let previous, !paused { elapsed += min(0.25, max(0, now-previous)) * speed }
        previous = now
        return elapsed
    }
}

struct GlyphInstance {
    var position: SIMD2<Float>
    var glyph: UInt32
    var padding: UInt32 = 0
    var color: SIMD4<Float>
}

struct RenderUniforms {
    var viewport: SIMD2<Float>
    var cell: SIMD2<Float>
}

struct RasterLayout: Equatable {
    let viewport: SIMD2<Float>
    let cell: SIMD2<Float>

    init(pixelSize: CGSize, logicalSize: CGSize, cellPoints: Float) {
        let width = max(1, pixelSize.width.rounded())
        let height = max(1, pixelSize.height.rounded())
        let scaleX = width / max(1, logicalSize.width)
        let scaleY = height / max(1, logicalSize.height)
        viewport = SIMD2(Float(width), Float(height))
        cell = SIMD2(
            Float(max(1, (CGFloat(cellPoints) * 0.60 * scaleX).rounded())),
            Float(max(1, (CGFloat(cellPoints) * scaleY).rounded()))
        )
    }
}

enum OrbitError: LocalizedError {
    case unavailable(String)
    var errorDescription: String? {
        switch self { case .unavailable(let text): return text }
    }
}
