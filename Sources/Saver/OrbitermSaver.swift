import AppKit
import ScreenSaver

@objc(glphSaverView)
final class glphSaverView: ScreenSaverView {
    private var metal: OrbitMetalView?
    private var failure: String?
    private var pendingStart = false
    @objc var renderedFrameCount: Int { metal?.renderer.frameCount ?? 0 }
    @objc var rendererPaused: Bool { metal?.isPaused ?? true }

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        do {
            var settings = SettingsStore.load()
            settings.paused = false
            let view = try OrbitMetalView(frame: bounds, bundle: Bundle(for: glphSaverView.self), settings: settings)
            animationTimeInterval = 1.0 / Double(view.preferredFramesPerSecond)
            view.respectOcclusion = false
            // ScreenSaverView owns the clock in this host. MetalKit stays in manual mode.
            view.allowedToAnimate = false
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            metal = view
        } catch { failure = error.localizedDescription }
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }
    override func startAnimation() {
        pendingStart = true
        super.startAnimation()
    }
    override func stopAnimation() {
        pendingStart = false
        metal?.allowedToAnimate = false
        super.stopAnimation()
    }
    override func animateOneFrame() {
        guard pendingStart, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        metal?.renderSingleFrame()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopAnimation() }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let failure {
            ("glph: " + failure).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.foregroundColor: NSColor.white])
        }
    }
    override var hasConfigureSheet: Bool { true }
    private var optionsWindow: NSWindow?
    override var configureSheet: NSWindow? {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 168), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "glph"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = OrbitPalette.panel
        let label = NSTextField(wrappingLabelWithString: "Параметры сцены берутся из настроек glph. После изменения перезапустите просмотр заставки.")
        label.font = .systemFont(ofSize: 13)
        label.textColor = OrbitPalette.primary
        label.frame = NSRect(x: 24, y: 80, width: 392, height: 64)
        window.contentView!.addSubview(label)
        let done = OrbitButton(title: "Готово", treatment: .primary, target: self, action: #selector(closeOptions))
        done.keyEquivalent = "\r"
        done.frame = NSRect(x: 304, y: 24, width: 112, height: 36)
        window.contentView!.addSubview(done)
        optionsWindow = window
        return window
    }
    @objc private func closeOptions() {
        if let window = optionsWindow { window.sheetParent?.endSheet(window) }
        optionsWindow = nil
    }
}
