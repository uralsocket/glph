import AppKit
import MetalKit
import ScreenSaver
import simd

@main
enum glphMain {
    static func main() {
        let app = NSApplication.shared
        NSWindow.allowsAutomaticWindowTabbing = false
        let args = CommandLine.arguments
        do {
            if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
                let renderer = try OrbitRenderer(bundle: .main)
                if args.count > i + 2 { renderer.settings.scene = SceneCatalog.validatedScene(Int(args[i + 2]) ?? 0) }
                try renderer.snapshot(url: URL(fileURLWithPath: args[i + 1]))
                print("Snapshot saved: \(args[i + 1])")
                return
            }
            if let i = args.firstIndex(of: "--self-test"), args.count > i + 1 {
                try selfTest(output: URL(fileURLWithPath: args[i + 1], isDirectory: true))
                return
            }
            if let i = args.firstIndex(of: "--test-saver"), args.count > i + 1 {
                try testSaver(url: URL(fileURLWithPath: args[i + 1]))
                return
            }
            if args.contains("--test-lifecycle") {
                try testLifecycle()
                return
            }
            if args.contains("--test-cadence") { try testCadence(); return }
            if let i = args.firstIndex(of: "--test-native"), args.count > i + 1 {
                try testNative(output: URL(fileURLWithPath: args[i + 1], isDirectory: true))
                return
            }
            if let i = args.firstIndex(of: "--test-backdrop"), args.count > i + 1 {
                try testBackdrop(output: URL(fileURLWithPath: args[i+1], isDirectory: true))
                return
            }
            if args.contains("--benchmark-geometry") {
                let scene = OrbitScene(); var settings = OrbitSettings(); settings.speed = 1
                for i in 0..<60 { _ = scene.frame(size: SIMD2(1920,1080), cell: SIMD2(7,12), time: Double(i)/10, settings: settings) }
                print("Ready"); fflush(stdout)
                let start = ProcessInfo.processInfo.systemUptime
                var frames = 0, glyphs = 0
                while ProcessInfo.processInfo.systemUptime - start < 5 {
                    let frame = scene.frame(size: SIMD2(1920,1080), cell: SIMD2(7,12), time: Double(frames)/10, settings: settings)
                    glyphs += frame.count; frames += 1
                }
                print("Geometry: \(frames) frames, \(glyphs) glyphs, \((ProcessInfo.processInfo.systemUptime-start)*1000/Double(frames)) ms/frame")
                return
            }
            if let i = args.firstIndex(of: "--benchmark-native"), args.count > i+1 {
                try benchmarkNative(output: URL(fileURLWithPath: args[i+1], isDirectory: true))
                return
            }
        } catch {
            fputs("glph: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
        app.setActivationPolicy(.accessory)
        let controller = AppController()
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }

    private static func selfTest(output: URL) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let renderer = try OrbitRenderer(bundle: .main)
        var report: [String: Any] = ["device": renderer.device.name, "resolution": "1920x1080", "frameRateTarget": 15]
        let scene = OrbitScene()
        for storedScene in [-1, 4, 5, 6, 7, 8, Int.max] {
            var stored = OrbitSettings(); stored.scene = storedScene
            guard stored.validated.scene == 0 else {
                throw OrbitError.unavailable("Удалённая сцена не заменена Солнечной системой.")
            }
        }
        report["removedSceneMigrationPassed"] = true
        var count = 0
        for sceneID in SceneCatalog.titles.indices {
            for size in [SIMD2<Float>(320, 240), SIMD2<Float>(1920, 1080), SIMD2<Float>(1080, 1920)] {
                var settings = OrbitSettings(); settings.scene = sceneID
                let frame = scene.frame(size: size, cell: .init(7.2, 12), time: 25, settings: settings)
                guard !frame.isEmpty, frame.allSatisfy({ $0.position.x.isFinite && $0.position.y.isFinite && $0.glyph < 128 && $0.position.x >= 0 && $0.position.y >= 0 }) else {
                    throw OrbitError.unavailable("Некорректная геометрия сцены \(sceneID).")
                }
                count += 1
                guard frame.allSatisfy({ $0.position.y >= 72 }) else { throw OrbitError.unavailable("В верхней зоне сцены остались надписи.") }
                if (1...3).contains(sceneID), scene.moonOrbitPointCount == 0 { throw OrbitError.unavailable("Отсутствуют траектории спутников.") }
                if sceneID == 0, scene.moonOrbitPointCount != 0 { throw OrbitError.unavailable("В общей сцене остались орбиты спутников.") }
                if sceneID == 3, simd_distance(scene.saturnAxisOnScreen,scene.saturnRingNormalOnScreen) > 0.0001 {
                    throw OrbitError.unavailable("Ось Сатурна и нормаль колец рассогласованы.")
                }
            }
            renderer.settings.scene = sceneID
            try renderer.snapshot(url: output.appendingPathComponent(String(format: "scene-%02d.png", sceneID)))
        }
        renderer.settings = OrbitSettings()
        try renderer.snapshot(url: output.appendingPathComponent("frame-later.png"), time: 45)
        let texture = try renderer.offscreen(width: 1920, height: 1080, time: 0)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        var cpu: [Double] = [], gpu: [Double] = []
        for i in 0..<240 {
            try autoreleasepool {
                try renderer.render(pass: pass, drawable: nil, pixelSize: CGSize(width: 1920, height: 1080),
                                    logicalSize: CGSize(width: 1920, height: 1080), time: Double(i) / 15, wait: true)
                if i >= 30 { cpu.append(renderer.cpuMilliseconds); gpu.append(renderer.gpuMilliseconds) }
            }
        }
        report["geometryCasesPassed"] = count
        var clock = AnimationClock()
        _ = clock.tick(now: 0, speed: 1, paused: false)
        _ = clock.tick(now: 0.1, speed: 1, paused: false)
        _ = clock.tick(now: 0.2, speed: 4, paused: false)
        _ = clock.tick(now: 10, speed: 4, paused: true)
        clock.reset()
        _ = clock.tick(now: 20, speed: 4, paused: false)
        let elapsed = clock.tick(now: 20.1, speed: 0.25, paused: false)
        guard abs(elapsed-0.525) < 0.0001 else { throw OrbitError.unavailable("Общий ползунок скорости не прошёл проверку времени.") }
        for sceneID in SceneCatalog.titles.indices {
            var settings = OrbitSettings(); settings.scene = sceneID
            let a = scene.frame(size: SIMD2(1920,1080),cell: SIMD2(7,12),time: 0,settings: settings)
            let b = scene.frame(size: SIMD2(1920,1080),cell: SIMD2(7,12),time: 10,settings: settings)
            guard a.count != b.count || zip(a,b).contains(where: { $0.position != $1.position || $0.glyph != $1.glyph || $0.color != $1.color }) else {
                throw OrbitError.unavailable("Сцена \(sceneID) не меняется со временем.")
            }
        }
        report["universalSpeedClockPassed"] = true
        report["animatedScenesPassed"] = SceneCatalog.titles.count
        report["saturnRingAxisConsistencyPassed"] = true
        report["overviewMoonOrbitsAbsent"] = true
        report["measuredFrames"] = cpu.count
        report["cpuEncodeMeanMs"] = cpu.reduce(0, +) / Double(cpu.count)
        report["gpuMeanMs"] = gpu.reduce(0, +) / Double(gpu.count)
        report["cpuEncodeP95Ms"] = cpu.sorted()[Int(Double(cpu.count - 1) * 0.95)]
        report["glyphsLastFrame"] = renderer.lastGlyphCount
        report["note"] = "Offscreen render timings only. Does not measure WindowServer, display, total CPU or battery energy."
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("render-benchmark.json"))
        print(String(decoding: data, as: UTF8.self))
    }

    private static func testSaver(url: URL) throws {
        guard let bundle = Bundle(url: url), bundle.load(), let type = bundle.principalClass as? NSView.Type else {
            throw OrbitError.unavailable("Не удалось загрузить bundle заставки.")
        }
        let view = try instantiateSaver(type, frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "glph Saver Test"; window.contentView = view; window.orderFrontRegardless()
        startSaver(view)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let before = view.value(forKey: "renderedFrameCount") as? Int ?? 0
        stopSaver(view)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let after = view.value(forKey: "renderedFrameCount") as? Int ?? 0
        view.removeFromSuperview()
        window.orderOut(nil)
        guard before >= 10, after == before else { throw OrbitError.unavailable("Заставка не прошла проверку start/stop: \(before) -> \(after).") }
        print("Saver bundle load + animation + stop passed: \(before) frames; no frames after stop.")
    }

    private static func testLifecycle() throws {
        let view = try OrbitMetalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500), bundle: .main, settings: OrbitSettings())
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view; window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        pumpEvents(for: 0.2)
        view.updatePlayback()
        pumpEvents(for: 1)
        guard view.renderer.frameCount >= 5 else { throw OrbitError.unavailable("Видимое окно не анимируется.") }
        var paused = OrbitSettings(); paused.paused = true
        view.apply(paused)
        let beforePause = view.renderer.frameCount
        pumpEvents(for: 0.4)
        guard view.animationPaused, view.renderer.frameCount == beforePause else { throw OrbitError.unavailable("Глобальная пауза оставила активный цикл.") }
        view.apply(OrbitSettings())
        pumpEvents(for: 0.5)
        guard view.renderer.frameCount > beforePause else { throw OrbitError.unavailable("Возобновление не сработало.") }
        window.orderOut(nil); view.updatePlayback()
        let beforeHide = view.renderer.frameCount
        pumpEvents(for: 0.5)
        guard view.animationPaused, view.renderer.frameCount == beforeHide, !FrameClock.shared.hasActiveAnimation else {
            throw OrbitError.unavailable("Скрытое окно: frames \(beforeHide)->\(view.renderer.frameCount), paused=\(view.isPaused), visible=\(window.isVisible), occluded=\(!window.occlusionState.contains(.visible)).")
        }
        view.removeFromSuperview()
        guard view.animationPaused else { throw OrbitError.unavailable("Отсоединённый renderer активен.") }
        print("Lifecycle passed: visible animation, manual pause, resume, hidden-window idle, detached-view idle.")
    }

    private static func testCadence() throws {
        let view = try OrbitMetalView(frame: NSRect(x: 0,y: 0,width: 640,height: 480),bundle: .main,settings: OrbitSettings())
        let window = NSWindow(contentRect: view.frame,styleMask: [.titled],backing: .buffered,defer: false)
        window.contentView = view;window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps: true)
        pumpEvents(for: 0.3);view.updatePlayback()
        let before=view.renderer.frameCount,requests=view.drawRequests,callbacks=view.renderer.drawCallbacks,misses=view.renderer.missingDrawables
        let start=ProcessInfo.processInfo.systemUptime
        pumpEvents(for: 3)
        let elapsed=ProcessInfo.processInfo.systemUptime-start,frames=view.renderer.frameCount-before
        print("Cadence: \(Double(frames)/elapsed) fps; \(view.drawRequests-requests) requests; \(view.renderer.drawCallbacks-callbacks) callbacks; \(view.renderer.missingDrawables-misses) unavailable drawables")
        window.orderOut(nil);view.removeFromSuperview()
        guard Double(frames)/elapsed >= Double(view.preferredFramesPerSecond)*0.85 else { throw OrbitError.unavailable("Частота отрисовки ниже заданной.") }
    }

    private static func testNative(output: URL) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let renderer = try OrbitRenderer(bundle: .main)
        var probePixels = 0
        for cell in [SIMD2(5, 9), SIMD2(7, 12), SIMD2(14, 24), SIMD2(11, 18), SIMD2(20, 34)] {
            probePixels += try renderer.verifyPixelMapping(cell: cell)
        }
        var screens: [[String: Any]] = []
        for (i, screen) in NSScreen.screens.enumerated() {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
            let view = try OrbitMetalView(frame: NSRect(origin: .zero, size: screen.frame.size), bundle: .main, settings: OrbitSettings())
            view.allowedToAnimate = false
            window.contentView = view
            view.updateNativeDrawableSize()
            let backing = view.convertToBacking(view.bounds).size
            guard view.drawableSize == CGSize(width: backing.width.rounded(), height: backing.height.rounded()) else {
                throw OrbitError.unavailable("Буфер не соответствует экрану \(screen.localizedName).")
            }
            let width = Int(view.drawableSize.width), height = Int(view.drawableSize.height)
            try view.renderer.snapshot(url: output.appendingPathComponent("screen-\(i)-\(width)x\(height).png"),
                                       width: width, height: height, logicalSize: view.bounds.size)
            guard view.renderer.lastViewport == SIMD2(Float(width), Float(height)),
                  view.renderer.lastCell.x.rounded() == view.renderer.lastCell.x,
                  view.renderer.lastCell.y.rounded() == view.renderer.lastCell.y,
                  view.renderer.atlasCell == SIMD2(Int(view.renderer.lastCell.x), Int(view.renderer.lastCell.y)) else {
                throw OrbitError.unavailable("Сетка или атлас не совпадают с пикселями экрана.")
            }
            var result: [String: Any] = ["name": screen.localizedName, "logicalWidth": view.bounds.width, "logicalHeight": view.bounds.height,
                                         "backingScale": window.backingScaleFactor, "drawableWidth": width, "drawableHeight": height,
                                         "cellPixelWidth": view.renderer.atlasCell.x, "cellPixelHeight": view.renderer.atlasCell.y]
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               let mode = CGDisplayCopyDisplayMode(number.uint32Value) {
                result["displayModePixelWidth"] = mode.pixelWidth
                result["displayModePixelHeight"] = mode.pixelHeight
            }
            screens.append(result)
            view.removeFromSuperview()
        }
        let report: [String: Any] = ["screens": screens, "glyphPixelsCompared": probePixels,
                                     "pixelMapping": "Atlas texels match framebuffer pixels one-to-one; no texture filtering."]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("native-raster.json"))
        print(String(decoding: data, as: UTF8.self))
    }

    private static func testBackdrop(output: URL) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let workspace = NSWorkspace.shared
        let before = NSScreen.screens.map { workspace.desktopImageURL(for: $0) }
        let beforeOptions = NSScreen.screens.map { screen in
            Dictionary(uniqueKeysWithValues: (workspace.desktopImageOptions(for: screen) ?? [:]).map { ($0.key.rawValue,$0.value) })
        }
        let manager = DesktopBackdrop(directory: output.appendingPathComponent("backdrop-recovery-test"))
        defer { try? manager.restore() }
        try manager.apply(to: NSScreen.screens)
        var during = NSScreen.screens.map { workspace.desktopImageURL(for: $0) }
        for _ in 0..<30 {
            if during.allSatisfy({ $0?.standardizedFileURL == manager.imageURL.standardizedFileURL }) { break }
            pumpEvents(for: 0.1)
            during = NSScreen.screens.map { workspace.desktopImageURL(for: $0) }
        }
        guard during.allSatisfy({ $0?.standardizedFileURL == manager.imageURL.standardizedFileURL }) else {
            throw OrbitError.unavailable("Подложка строки меню: ожидалось \(manager.imageURL.absoluteString), получено \(during.map { $0?.absoluteString ?? "none" }).")
        }
        // Simulate restarting the app and recovering its saved desktop state.
        let recovered = DesktopBackdrop(directory: output.appendingPathComponent("backdrop-recovery-test"))
        try recovered.restore()
        _ = waitUntil { NSScreen.screens.map { workspace.desktopImageURL(for: $0) } == before }
        recovered.confirmRestoration()
        let after = NSScreen.screens.map { workspace.desktopImageURL(for: $0) }
        guard before == after else { throw OrbitError.unavailable("Исходные системные обои не восстановились.") }
        for (i, screen) in NSScreen.screens.enumerated() {
            let afterOptions = Dictionary(uniqueKeysWithValues: (workspace.desktopImageOptions(for: screen) ?? [:]).map { ($0.key.rawValue,$0.value) })
            guard NSDictionary(dictionary: beforeOptions[i]).isEqual(to: afterOptions) else {
                throw OrbitError.unavailable("Параметры исходных обоев не восстановились.")
            }
        }
        if let screen = NSScreen.screens.first, let original = before.first! {
            let temporaryOriginal = output.appendingPathComponent("temporary-original.png")
            if FileManager.default.fileExists(atPath: temporaryOriginal.path) { try FileManager.default.removeItem(at: temporaryOriginal) }
            try FileManager.default.copyItem(at: original, to: temporaryOriginal)
            let options = Dictionary(uniqueKeysWithValues: beforeOptions[0].map { (NSWorkspace.DesktopImageOptionKey(rawValue: $0.key),$0.value) })
            defer {
                try? workspace.setDesktopImageURL(original, for: screen, options: options)
                _ = waitUntil { workspace.desktopImageURL(for: screen) == original }
            }
            try workspace.setDesktopImageURL(temporaryOriginal, for: screen, options: options)
            guard waitUntil({ workspace.desktopImageURL(for: screen)?.standardizedFileURL == temporaryOriginal.standardizedFileURL }) else {
                throw OrbitError.unavailable("Не удалось подготовить проверку исчезнувшего исходного фона.")
            }
            try manager.apply(to: [screen])
            guard waitUntil({ workspace.desktopImageURL(for: screen)?.standardizedFileURL == manager.imageURL.standardizedFileURL }) else {
                throw OrbitError.unavailable("Не удалось включить подложку при проверке резервной копии.")
            }
            try FileManager.default.removeItem(at: temporaryOriginal)
            let afterDeletion = DesktopBackdrop(directory: output.appendingPathComponent("backdrop-recovery-test"))
            try afterDeletion.restore()
            let expectedImage = try Data(contentsOf: original)
            let restored = waitUntil {
                guard let fallback = workspace.desktopImageURL(for: screen),
                      let bytes = try? Data(contentsOf: fallback) else { return false }
                return fallback.lastPathComponent.hasPrefix("original-") && bytes == expectedImage
            }
            afterDeletion.confirmRestoration()
            guard restored else {
                throw OrbitError.unavailable("Резервная копия фона: текущий адрес \(workspace.desktopImageURL(for: screen)?.path ?? "none").")
            }
        }
        let report: [String: Any] = ["before": before.map { $0?.absoluteString ?? "none" },
                                     "during": during.map { $0?.absoluteString ?? "none" },
                                     "after": after.map { $0?.absoluteString ?? "none" },
                                     "persistedRecoveryPassed": true, "desktopOptionsRestored": true,
                                     "deletedOriginalRecoveryPassed": true]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("backdrop-test.json"))
        print("Desktop backdrop apply + persisted recovery + original/options restore + deleted-source fallback passed on \(before.count) displays.")
    }

    private static func benchmarkNative(output: URL) throws {
        var results: [[String: Any]] = []
        for screen in NSScreen.screens {
            try autoreleasepool {
                let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
                let view = try OrbitMetalView(frame: NSRect(origin: .zero, size: screen.frame.size), bundle: .main, settings: OrbitSettings())
                view.allowedToAnimate = false; window.contentView = view; view.updateNativeDrawableSize()
                let renderer = view.renderer, pixels = view.drawableSize, logical = view.bounds.size
                let texture = try renderer.offscreen(width: Int(pixels.width), height: Int(pixels.height), time: 0, logicalSize: logical)
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = texture
                pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
                pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1)
                for sceneID in SceneCatalog.titles.indices {
                    renderer.settings.scene = sceneID; renderer.settings.speed = 1
                    var cpu: [Double] = [], gpu: [Double] = []
                    for i in 0..<140 {
                        try autoreleasepool {
                            try renderer.render(pass: pass, drawable: nil, pixelSize: pixels, logicalSize: logical, time: Double(i)/10, wait: true)
                            if i >= 20 { cpu.append(renderer.cpuMilliseconds); gpu.append(renderer.gpuMilliseconds) }
                        }
                    }
                    results.append(["screen": screen.localizedName, "scene": sceneID, "width": pixels.width, "height": pixels.height,
                                    "frames": cpu.count, "cpuMeanMs": cpu.reduce(0,+)/Double(cpu.count),
                                    "cpuP95Ms": cpu.sorted()[Int(Double(cpu.count-1)*0.95)],
                                    "gpuMeanMs": gpu.reduce(0,+)/Double(gpu.count), "glyphs": renderer.lastGlyphCount])
                }
                view.removeFromSuperview()
            }
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: ["results": results, "note": "Native backing resolutions; offscreen timings exclude WindowServer/display. Scene IDs follow SceneCatalog."], options: [.prettyPrinted,.sortedKeys])
        try data.write(to: output.appendingPathComponent("native-benchmark.json"))
        print(String(decoding: data, as: UTF8.self))
    }

    private static func pumpEvents(for seconds: TimeInterval) {
        // RunLoop alone doesn't dispatch AppKit window/occlusion events in a CLI test host.
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.03)), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            NSApp.updateWindows()
        }
    }

    private static func waitUntil(_ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(4)
        while Date() < end {
            if condition() { return true }
            pumpEvents(for: 0.1)
        }
        return condition()
    }
}
