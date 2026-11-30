import AppKit
import MetalKit
import CoreText

final class OrbitRenderer: NSObject, MTKViewDelegate {
    private static var pipelineCache: [String: MTLRenderPipelineState] = [:]
    private static var atlasCache: [String: MTLTexture] = [:]
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var atlas: MTLTexture?
    private(set) var atlasCell = SIMD2<Int>(repeating: 0)
    private(set) var lastViewport = SIMD2<Float>(repeating: 0)
    private(set) var lastCell = SIMD2<Float>(repeating: 0)
    private let scene = OrbitScene()
    private let semaphore = DispatchSemaphore(value: 2)
    private var buffers: [MTLBuffer] = []
    private let initialCapacity = 4096
    private var slot = 0
    private var clock = AnimationClock()
    var singleFrameRequested = false
    var settings = OrbitSettings()
    private(set) var frameCount = 0
    private(set) var lastGlyphCount = 0
    private(set) var cpuMilliseconds: Double = 0
    private(set) var gpuMilliseconds: Double = 0
    private(set) var drawCallbacks = 0
    private(set) var missingDrawables = 0

    init(bundle: Bundle) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw OrbitError.unavailable("Metal недоступен на этом Mac.")
        }
        self.device = device
        self.queue = queue
        pipeline = try Self.makePipeline(device: device, bundle: bundle)
        super.init()
        buffers = try (0..<2).map { _ in
            guard let buffer = device.makeBuffer(length: initialCapacity * MemoryLayout<GlyphInstance>.stride, options: .storageModeShared) else {
                throw OrbitError.unavailable("Не удалось выделить буфер Metal.")
            }
            return buffer
        }
    }

    private static func makePipeline(device: MTLDevice, bundle: Bundle) throws -> MTLRenderPipelineState {
        let key = bundle.bundleURL.path + "#" + String(device.registryID)
        if let cached = pipelineCache[key] { return cached }
        let library: MTLLibrary
        if let url = bundle.url(forResource: "Glyphs", withExtension: "metallib") {
            library = try device.makeLibrary(URL: url)
        } else if let url = bundle.url(forResource: "Glyphs", withExtension: "metal") {
            // The system Metal compiler compiles this tiny shader once at startup.
            // This also supports Xcode installations without the optional Metal toolchain.
            library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        } else {
            throw OrbitError.unavailable("В приложении отсутствует шейдер. Запустите scripts/build.sh.")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "glyphVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "glyphFragment")
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = .bgra8Unorm
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .sourceAlpha
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let state = try device.makeRenderPipelineState(descriptor: descriptor)
        pipelineCache[key] = state
        return state
    }

    private static func makeAtlas(device: MTLDevice, cell: SIMD2<Int>) throws -> MTLTexture {
        let key = "\(device.registryID):\(cell.x)x\(cell.y)"
        if let cached = atlasCache[key] { return cached }
        let width = 16 * cell.x, height = 8 * cell.y
        var pixels = [UInt8](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else {
                throw OrbitError.unavailable("Не удалось создать атлас символов.")
            }
            context.setFillColor(gray: 1, alpha: 1)
            context.setShouldAntialias(true)
            context.setShouldSubpixelPositionFonts(false)
            let fontSize = floor(min(CGFloat(cell.y) * 0.84, CGFloat(cell.x) / 0.61))
            let font = CTFontCreateWithName("Menlo" as CFString, max(1, fontSize), nil)
            let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
            let baseline = floor((CGFloat(cell.y) - ascent - descent) / 2 + descent)
            for ascii in 33...126 {
                let string = NSAttributedString(string: String(UnicodeScalar(ascii)!), attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
                ])
                let line = CTLineCreateWithAttributedString(string)
                let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
                let inset = floor((CGFloat(cell.x) - advance) / 2)
                context.textPosition = CGPoint(x: CGFloat((ascii % 16) * cell.x) + inset,
                                               y: CGFloat(height - (ascii / 16 + 1) * cell.y) + baseline)
                CTLineDraw(line, context)
            }
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw OrbitError.unavailable("Не удалось загрузить атлас символов.")
        }
        pixels.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes.baseAddress!, bytesPerRow: width)
        }
        atlasCache[key] = texture
        return texture
    }

    func resetClock() { clock.reset() }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        drawCallbacks += 1
        // A display-link callback may already be queued when a window becomes hidden.
        guard !view.isPaused || singleFrameRequested else { return }
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor else { missingDrawables += 1; return }
        let now = ProcessInfo.processInfo.systemUptime
        let sceneTime = clock.tick(now: now, speed: settings.speed, paused: settings.paused)
        do {
            try render(pass: pass, drawable: drawable, pixelSize: view.drawableSize, logicalSize: view.bounds.size, time: sceneTime, wait: false)
        } catch { NSLog("glph render: %@", error.localizedDescription) }
    }

    @discardableResult
    func render(pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable?, pixelSize: CGSize, logicalSize: CGSize,
                time: Double, wait: Bool) throws -> MTLCommandBuffer {
        let start = ProcessInfo.processInfo.systemUptime
        let raster = RasterLayout(pixelSize: pixelSize, logicalSize: logicalSize, cellPoints: settings.cellSize)
        let size = raster.viewport, cell = raster.cell
        let atlasSize = SIMD2(Int(cell.x), Int(cell.y))
        if atlas == nil || atlasCell != atlasSize {
            atlas = try Self.makeAtlas(device: device, cell: atlasSize)
            atlasCell = atlasSize
        }
        lastViewport = size
        lastCell = cell
        semaphore.wait()
        let instanceCount = scene.prepareFrame(size: size, cell: cell, time: time, settings: settings)
        let required = max(1, instanceCount * MemoryLayout<GlyphInstance>.stride)
        if buffers[slot].length < required {
            let length = max(required, buffers[slot].length * 2)
            guard let replacement = device.makeBuffer(length: length, options: .storageModeShared) else {
                semaphore.signal()
                throw OrbitError.unavailable("Не удалось расширить буфер сцены.")
            }
            buffers[slot] = replacement
        }
        let buffer = buffers[slot]
        slot = (slot + 1) % buffers.count
        scene.copyFrame(to: buffer.contents().assumingMemoryBound(to: GlyphInstance.self), cell: cell)
        guard let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            semaphore.signal()
            throw OrbitError.unavailable("Не удалось создать команду Metal.")
        }
        var uniforms = RenderUniforms(viewport: size, cell: cell)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RenderUniforms>.stride, index: 1)
        encoder.setFragmentTexture(atlas, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: instanceCount)
        encoder.endEncoding()
        if let drawable { command.present(drawable) }
        let gate = semaphore
        command.addCompletedHandler { _ in gate.signal() }
        cpuMilliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1000
        frameCount += 1
        lastGlyphCount = instanceCount
        command.commit()
        if wait {
            command.waitUntilCompleted()
            guard command.status == .completed else { throw command.error ?? OrbitError.unavailable("Ошибка GPU.") }
            gpuMilliseconds = (command.gpuEndTime - command.gpuStartTime) * 1000
        }
        return command
    }

    func offscreen(width: Int, height: Int, time: Double, logicalSize: CGSize? = nil) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw OrbitError.unavailable("Не удалось создать изображение.")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        try render(pass: pass, drawable: nil, pixelSize: CGSize(width: width, height: height), logicalSize: logicalSize ?? CGSize(width: width, height: height), time: time, wait: true)
        return texture
    }

    func snapshot(url: URL, width: Int = 1920, height: Int = 1080, time: Double = 25, logicalSize: CGSize? = nil) throws {
        let texture = try offscreen(width: width, height: height, time: time, logicalSize: logicalSize)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw OrbitError.unavailable("Не удалось записать PNG.")
        }
        try png.write(to: url)
    }

    func verifyPixelMapping(cell: SIMD2<Int>) throws -> Int {
        let glyphs = Array("MW.@%A".utf8)
        let probeAtlas = try Self.makeAtlas(device: device, cell: cell)
        let width = cell.x * glyphs.count, height = cell.y
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = .renderTarget
        guard let target = device.makeTexture(descriptor: descriptor), let command = queue.makeCommandBuffer() else {
            throw OrbitError.unavailable("Не удалось создать тест пикселей.")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        let instances = glyphs.enumerated().map { i, glyph in
            GlyphInstance(position: SIMD2(Float(i * cell.x), 0), glyph: UInt32(glyph), color: SIMD4(repeating: 1))
        }
        let buffer = instances.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
        guard let buffer, let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw OrbitError.unavailable("Не удалось закодировать тест пикселей.")
        }
        var uniforms = RenderUniforms(viewport: SIMD2(Float(width), Float(height)), cell: SIMD2(Float(cell.x), Float(cell.y)))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RenderUniforms>.stride, index: 1)
        encoder.setFragmentTexture(probeAtlas, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: glyphs.count)
        encoder.endEncoding(); command.commit(); command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? OrbitError.unavailable("Ошибка GPU в тесте пикселей.") }
        var actual = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&actual, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        var compared = 0
        for (i, glyph) in glyphs.enumerated() {
            var expected = [UInt8](repeating: 0, count: cell.x * cell.y)
            probeAtlas.getBytes(&expected, bytesPerRow: cell.x,
                                from: MTLRegionMake2D(Int(glyph) % 16 * cell.x, Int(glyph) / 16 * cell.y, cell.x, cell.y), mipmapLevel: 0)
            guard expected.contains(where: { $0 > 0 }) else { throw OrbitError.unavailable("Пустой символ в атласе.") }
            for y in 0..<height {
                for x in 0..<cell.x {
                    let offset = (y * width + i * cell.x + x) * 4
                    let value = Int(expected[y * cell.x + x])
                    guard (0..<3).allSatisfy({ abs(Int(actual[offset + $0]) - value) <= 1 }) else {
                        throw OrbitError.unavailable("Символ \(glyph) масштабируется: ячейка \(cell), пиксель \(x),\(y).")
                    }
                    compared += 1
                }
            }
        }
        return compared
    }
}

final class OrbitMetalView: MTKView {
    let renderer: OrbitRenderer
    var allowedToAnimate = true { didSet { updatePlayback() } }
    var respectOcclusion = true
    private(set) var animationPaused = true
    private(set) var drawRequests = 0

    init(frame: NSRect, bundle: Bundle, settings: OrbitSettings) throws {
        renderer = try OrbitRenderer(bundle: bundle)
        super.init(frame: frame, device: renderer.device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColorMake(0, 0, 0, 1)
        framebufferOnly = true
        isPaused = true
        enableSetNeedsDisplay = false
        autoResizeDrawable = false
        layer?.isOpaque = true
        if let metalLayer = layer as? CAMetalLayer { metalLayer.maximumDrawableCount = 2 }
        delegate = renderer
        apply(settings)
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    deinit { NotificationCenter.default.removeObserver(self) }

    func apply(_ settings: OrbitSettings) {
        renderer.settings = settings.validated
        preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? min(10, settings.fps) : settings.fps
        updatePlayback()
        if animationPaused, window?.isVisible == true { renderSingleFrame() }
    }

    func renderSingleFrame() {
        drawRequests += 1
        renderer.singleFrameRequested = true
        draw()
        renderer.singleFrameRequested = false
    }

    override func layout() {
        super.layout()
        updateNativeDrawableSize()
    }

    func updateNativeDrawableSize() {
        // Derive pixels from this view's actual backing store, never a global screen or a resolution cap.
        let backing = convertToBacking(bounds)
        let native = CGSize(width: max(1, backing.width.rounded()), height: max(1, backing.height.rounded()))
        if drawableSize != native { drawableSize = native }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateNativeDrawableSize()
        if animationPaused, window?.isVisible == true { renderSingleFrame() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateNativeDrawableSize()
        updatePlayback()
    }
    override func viewDidHide() { super.viewDidHide(); updatePlayback() }
    override func viewDidUnhide() { super.viewDidUnhide(); updatePlayback() }
    @objc private func visibilityChanged(_ note: Notification) {
        if let changed = note.object as? NSWindow, changed === window { updatePlayback() }
    }
    @objc private func powerChanged() { apply(renderer.settings) }

    func updatePlayback() {
        let visible = window?.isVisible == true && !isHiddenOrHasHiddenAncestor && (!respectOcclusion || window!.occlusionState.contains(.visible))
        let pause = !allowedToAnimate || !visible || renderer.settings.paused
        if pause != animationPaused {
            animationPaused = pause
            renderer.resetClock()
            if pause && !visible { releaseDrawables() }
        }
        isPaused = true
        FrameClock.shared.update(self)
    }
}
