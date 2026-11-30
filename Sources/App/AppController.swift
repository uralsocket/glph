import AppKit
import MetalKit
import CoreGraphics

final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settings = SettingsStore.load()
    private var settingsWindow: NSWindow!
    private var preview: OrbitMetalView!
    private var desktops: [DesktopWindow] = []
    private var statusItem: NSStatusItem!
    private var wallpaperButton: NSButton!
    private var pauseButton: NSButton!
    private var statusLabel: NSTextField!
    private var speedLabel: NSTextField!
    private var sceneDetails: NSTextField!
    private var rotateControl: NSButton!
    private var namesControl: NSButton!
    private var wallpaperItem: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var asleep = false
    private var locked = false
    private var saverActive = false
    private var saverPreviewWindow: NSWindow?
    private var saverPreviewView: NSView?
    private var saverBundle: Bundle?
    private var diagnosticTimer: Timer?
    private let desktopBackdrop = DesktopBackdrop()
    private var terminating = false
    private let diagnosticPath: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--diagnostics"), args.count > i + 1 else { return nil }
        return args[i + 1]
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            if !CommandLine.arguments.contains("--wallpaper") { try desktopBackdrop.restore() }
            try makeWindow()
            makeMenu()
            observeLifecycle()
            showSettings(nil)
            if CommandLine.arguments.contains("--wallpaper") { toggleWallpaper(nil) }
            if diagnosticPath != nil {
                diagnosticTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.writeDiagnostics() }
            }
        } catch { present(error); NSApp.terminate(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        terminating = true
        stopWallpapers()
        desktopBackdrop.confirmRestoration()
        finishTermination(attempt: 0)
        return .terminateLater
    }
    private func finishTermination(attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now()+0.1) { [weak self] in
            guard let self else { return }
            self.desktopBackdrop.confirmRestoration()
            if (self.desktopBackdrop.hasPendingRestoration || attempt < 4) && attempt < 30 { self.finishTermination(attempt: attempt+1) }
            else { NSApp.reply(toApplicationShouldTerminate: true) }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(nil)
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        diagnosticTimer?.invalidate()
        stopWallpapers()
    }

    private func makeMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "character.cursor.ibeam", accessibilityDescription: "glph")
        statusItem.button?.toolTip = "glph — живые обои"
        let menu = NSMenu()
        menu.addItem(withTitle: "glph", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        addItem("Настройки…", #selector(showSettings), "", to: menu)
        wallpaperItem = addItem("Включить живые обои", #selector(toggleWallpaper), "", to: menu)
        pauseItem = addItem("Пауза", #selector(togglePause), "", to: menu)
        menu.addItem(.separator())
        addItem("Просмотр заставки…", #selector(previewSaver), "", to: menu)
        addItem("Установить заставку…", #selector(installSaver), "", to: menu)
        menu.addItem(.separator())
        addItem("Завершить glph", #selector(quit), "q", to: menu)
        statusItem.menu = menu
        let main = NSMenu()
        let appMenu = NSMenu()
        addItem("Настройки…", #selector(showSettings), ",", to: appMenu)
        appMenu.addItem(.separator())
        addItem("Завершить glph", #selector(quit), "q", to: appMenu)
        let appItem = NSMenuItem(); appItem.submenu = appMenu; main.addItem(appItem)
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let editItem = NSMenuItem(); editItem.submenu = edit; main.addItem(editItem)
        let windows = NSMenu(title: "Окно")
        addItem("Закрыть окно", #selector(closeActiveWindow), "w", to: windows)
        let windowsItem = NSMenuItem(); windowsItem.submenu = windows; main.addItem(windowsItem)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
        updateUI()
    }

    @discardableResult
    private func addItem(_ title: String, _ action: Selector, _ key: String, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self; menu.addItem(item); return item
    }

    private func makeWindow() throws {
        settingsWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        settingsWindow.title = "glph"
        settingsWindow.minSize = NSSize(width: 920, height: 660)
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.tabbingMode = .disallowed
        settingsWindow.delegate = self
        settingsWindow.appearance = NSAppearance(named: .darkAqua)
        settingsWindow.backgroundColor = OrbitPalette.background
        settingsWindow.center()
        let root = NSStackView(); root.orientation = .horizontal; root.spacing = 0; root.alignment = .top
        root.translatesAutoresizingMaskIntoConstraints = false
        settingsWindow.contentView!.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: settingsWindow.contentView!.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: settingsWindow.contentView!.trailingAnchor),
            root.topAnchor.constraint(equalTo: settingsWindow.contentView!.topAnchor),
            root.bottomAnchor.constraint(equalTo: settingsWindow.contentView!.bottomAnchor)
        ])
        let left = NSStackView(); left.orientation = .vertical; left.alignment = .leading; left.spacing = 8
        left.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        left.addArrangedSubview(label("glph", size: 22, color: OrbitPalette.primary, weight: .medium))
        let subtitle = label("Живые ASCII-обои", size: 13, color: OrbitPalette.secondary)
        left.addArrangedSubview(subtitle)
        left.setCustomSpacing(20, after: subtitle)
        preview = try OrbitMetalView(frame: .zero, bundle: .main, settings: settings)
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 8; preview.layer?.masksToBounds = true
        preview.layer?.borderWidth = 1
        preview.layer?.borderColor = OrbitPalette.primary.withAlphaComponent(0.08).cgColor
        left.addArrangedSubview(preview)
        left.setCustomSpacing(16, after: preview)
        sceneDetails = label("", size: 12, color: OrbitPalette.accent)
        sceneDetails.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        sceneDetails.maximumNumberOfLines = 2
        sceneDetails.lineBreakMode = .byWordWrapping
        left.addArrangedSubview(sceneDetails)
        let right = NSStackView(); right.orientation = .vertical; right.alignment = .leading; right.spacing = 16
        right.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        right.wantsLayer = true; right.layer?.backgroundColor = OrbitPalette.panel.cgColor
        func group(_ title: String, _ control: NSView) {
            let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
            stack.addArrangedSubview(label(title, size: 12, color: OrbitPalette.secondary))
            stack.addArrangedSubview(control)
            control.translatesAutoresizingMaskIntoConstraints = false
            control.widthAnchor.constraint(equalToConstant: 232).isActive = true
            right.addArrangedSubview(stack)
        }
        let scenes = NSPopUpButton(frame: .zero, pullsDown: false)
        scenes.addItems(withTitles: SceneCatalog.titles)
        scenes.selectItem(at: settings.scene); scenes.target = self; scenes.action = #selector(sceneChanged)
        scenes.setAccessibilityIdentifier("scene-picker"); group("Сцена", scenes)
        let theme = NSPopUpButton(frame: .zero, pullsDown: false)
        theme.addItems(withTitles: ["Цвет сцены", "Янтарный", "Фосфорный"])
        theme.selectItem(at: settings.theme); theme.target = self; theme.action = #selector(themeChanged)
        group("Палитра", theme)
        let size = NSSegmentedControl(labels: ["Мелкие", "Средние", "Крупные"], trackingMode: .selectOne, target: self, action: #selector(sizeChanged))
        size.selectedSegment = settings.cellSize < 11 ? 0 : settings.cellSize > 14 ? 2 : 1
        group("Символы", size)
        speedLabel = label("", size: 12, color: OrbitPalette.secondary)
        speedLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let speedGroup = NSStackView(); speedGroup.orientation = .vertical; speedGroup.alignment = .leading; speedGroup.spacing = 8
        speedGroup.addArrangedSubview(speedLabel)
        let speed = NSSlider(value: log2(settings.speed), minValue: -2, maxValue: 2, target: self, action: #selector(speedChanged))
        speed.numberOfTickMarks = 5; speed.allowsTickMarkValuesOnly = false; speed.isContinuous = true
        speed.setAccessibilityLabel("Скорость анимации"); speed.widthAnchor.constraint(equalToConstant: 232).isActive = true
        speedGroup.addArrangedSubview(speed); right.addArrangedSubview(speedGroup)
        let options = NSStackView(); options.orientation = .vertical; options.alignment = .leading; options.spacing = 8
        let rotate = NSButton(checkboxWithTitle: "Вращение камеры", target: self, action: #selector(rotateChanged))
        rotateControl = rotate
        rotate.state = settings.rotateCamera ? .on : .off; options.addArrangedSubview(rotate)
        let names = NSButton(checkboxWithTitle: "Названия объектов", target: self, action: #selector(labelsChanged))
        namesControl = names
        names.state = settings.showLabels ? .on : .off; options.addArrangedSubview(names)
        right.addArrangedSubview(options)
        let spacer = NSView(); right.addArrangedSubview(spacer)
        statusLabel = label("", size: 12, color: OrbitPalette.secondary)
        statusLabel.maximumNumberOfLines = 2; statusLabel.lineBreakMode = .byWordWrapping
        right.addArrangedSubview(statusLabel); right.setCustomSpacing(12, after: statusLabel)
        wallpaperButton = OrbitButton(title: "Включить обои", treatment: .primary, target: self, action: #selector(toggleWallpaper))
        wallpaperButton.setAccessibilityIdentifier("wallpaper-toggle")
        right.addArrangedSubview(wallpaperButton); right.setCustomSpacing(8, after: wallpaperButton)
        let buttons = NSStackView(); buttons.orientation = .horizontal; buttons.spacing = 8
        pauseButton = OrbitButton(title: "Пауза", target: self, action: #selector(togglePause))
        let saver = OrbitButton(title: "Заставка…", target: self, action: #selector(showSaverMenu))
        buttons.addArrangedSubview(pauseButton); buttons.addArrangedSubview(saver)
        pauseButton.widthAnchor.constraint(equalToConstant: 112).isActive = true
        saver.widthAnchor.constraint(equalToConstant: 112).isActive = true
        right.addArrangedSubview(buttons); right.setCustomSpacing(8, after: buttons)
        let hide = OrbitButton(title: "Свернуть в меню", treatment: .quiet, target: self, action: #selector(hideSettings))
        right.addArrangedSubview(hide)
        root.addArrangedSubview(left); root.addArrangedSubview(right)
        NSLayoutConstraint.activate([
            left.heightAnchor.constraint(equalTo: root.heightAnchor),
            left.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -280),
            right.heightAnchor.constraint(equalTo: root.heightAnchor), right.widthAnchor.constraint(equalToConstant: 280),
            preview.widthAnchor.constraint(equalTo: left.widthAnchor, constant: -48),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
            sceneDetails.widthAnchor.constraint(equalTo: preview.widthAnchor),
            wallpaperButton.widthAnchor.constraint(equalToConstant: 232),
            hide.widthAnchor.constraint(equalToConstant: 232), statusLabel.widthAnchor.constraint(equalToConstant: 232),
            spacer.heightAnchor.constraint(greaterThanOrEqualToConstant: 16)
        ])
        preview.setContentHuggingPriority(.defaultLow, for: .vertical)
        left.setContentHuggingPriority(.defaultLow, for: .horizontal)
        updateUI()
    }

    private func label(_ text: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.systemFont(ofSize: size, weight: weight); field.textColor = color
        return field
    }

    private func observeLifecycle() {
        let local = NotificationCenter.default
        local.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(displaySleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displayWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionBecameActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(sessionResigned), name: .init("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(sessionBecameActive), name: .init("com.apple.screenIsUnlocked"), object: nil)
        distributed.addObserver(self, selector: #selector(saverStarted), name: .init("com.apple.screensaver.didstart"), object: nil)
        distributed.addObserver(self, selector: #selector(saverStopped), name: .init("com.apple.screensaver.didstop"), object: nil)
    }

    @objc private func displaySleep() { asleep = true; refreshPlayback() }
    @objc private func displayWake() { asleep = false; refreshPlayback() }
    @objc private func sessionResigned() { locked = true; refreshPlayback() }
    @objc private func sessionBecameActive() { locked = false; refreshPlayback() }
    @objc private func saverStarted() { saverActive = true; refreshPlayback() }
    @objc private func saverStopped() { saverActive = false; refreshPlayback() }
    @objc private func screensChanged() {
        guard !desktops.isEmpty else { return }
        stopWallpapers()
        do { try startWallpapers() } catch { present(error) }
        updateUI()
    }

    private func refreshPlayback() {
        let active = !asleep && !locked && !saverActive && saverPreviewWindow == nil
        preview?.allowedToAnimate = active
        desktops.forEach { ($0.contentView as? OrbitMetalView)?.allowedToAnimate = active }
    }

    private func startWallpapers() throws {
        var created: [DesktopWindow] = []
        do {
            for screen in NSScreen.screens {
                let window = DesktopWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
                window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
                window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                window.ignoresMouseEvents = true; window.hasShadow = false; window.isOpaque = true
                window.appearance = NSAppearance(named: .darkAqua)
                window.backgroundColor = .black; window.isReleasedWhenClosed = false
                let view = try OrbitMetalView(frame: NSRect(origin: .zero, size: screen.frame.size), bundle: .main, settings: settings)
                view.autoresizingMask = [.width, .height]
                window.contentView = view
                window.setFrame(screen.frame, display: false)
                window.orderFrontRegardless()
                created.append(window)
            }
            try desktopBackdrop.apply(to: NSScreen.screens)
        } catch {
            created.forEach { ($0.contentView as? OrbitMetalView)?.allowedToAnimate = false; $0.close() }
            try? desktopBackdrop.restore()
            throw error
        }
        desktops = created
        refreshPlayback()
    }

    private func stopWallpapers() {
        desktops.forEach { ($0.contentView as? OrbitMetalView)?.allowedToAnimate = false; $0.contentView = nil; $0.close() }
        desktops.removeAll()
        do { try desktopBackdrop.restore() } catch { NSLog("glph desktop restore: %@", error.localizedDescription) }
    }

    @objc func showSettings(_ sender: Any?) {
        settingsWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        preview.updatePlayback()
    }
    @objc func toggleWallpaper(_ sender: Any?) {
        guard !terminating else { return }
        do { if desktops.isEmpty { try startWallpapers() } else { stopWallpapers() } }
        catch { present(error) }
        updateUI()
    }
    @objc func togglePause(_ sender: Any?) { settings.paused.toggle(); settingsChanged() }
    @objc private func sceneChanged(_ sender: NSPopUpButton) { settings.scene = sender.indexOfSelectedItem; settingsChanged() }
    @objc private func themeChanged(_ sender: NSPopUpButton) { settings.theme = sender.indexOfSelectedItem; settingsChanged() }
    @objc private func sizeChanged(_ sender: NSSegmentedControl) { settings.cellSize = [9, 12, 17][max(0, sender.selectedSegment)]; settingsChanged() }
    @objc private func speedChanged(_ sender: NSSlider) { settings.speed = pow(2,sender.doubleValue); settingsChanged() }
    @objc private func rotateChanged(_ sender: NSButton) { settings.rotateCamera = sender.state == .on; settingsChanged() }
    @objc private func labelsChanged(_ sender: NSButton) { settings.showLabels = sender.state == .on; settingsChanged() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func hideSettings() { settingsWindow.orderOut(nil); preview.updatePlayback() }
    @objc private func closeActiveWindow() {
        if let saverPreviewWindow, saverPreviewWindow.isKeyWindow { saverPreviewWindow.performClose(nil) }
        else { hideSettings() }
    }

    private func settingsChanged() {
        SettingsStore.save(settings)
        preview.apply(settings)
        desktops.forEach { ($0.contentView as? OrbitMetalView)?.apply(settings) }
        updateUI()
    }

    private func updateUI() {
        wallpaperButton?.title = desktops.isEmpty ? "Включить обои" : "Выключить обои"
        wallpaperItem?.title = wallpaperButton?.title ?? "Включить живые обои"
        wallpaperItem?.state = desktops.isEmpty ? .off : .on
        pauseButton?.title = settings.paused ? "Продолжить" : "Пауза"
        pauseItem?.title = pauseButton?.title ?? "Пауза"
        speedLabel?.stringValue = "Скорость · " + String(format: "%.2g", settings.speed).replacingOccurrences(of: ".", with: ",") + "×"
        statusLabel?.stringValue = desktops.isEmpty ? "Обои выключены" : settings.paused ? "Обои на паузе" : "Обои на \(desktops.count) экранах"
        if ProcessInfo.processInfo.isLowPowerModeEnabled { statusLabel?.stringValue += "\nЭкономия энергии" }
        sceneDetails?.stringValue = SceneCatalog.descriptions[settings.scene]
        rotateControl?.isEnabled = settings.scene != 5
        namesControl?.isEnabled = settings.scene < 4
    }

    private var bundledSaverURL: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/glph.saver") }
    @objc private func installSaver(_ sender: Any?) { NSWorkspace.shared.open(bundledSaverURL) }
    @objc private func showSaverMenu(_ sender: NSButton) {
        let menu = NSMenu()
        addItem("Предпросмотр", #selector(previewSaver), "", to: menu)
        addItem("Установить в macOS…", #selector(installSaver), "", to: menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    @objc private func previewSaver(_ sender: Any?) {
        if let window = saverPreviewWindow { window.makeKeyAndOrderFront(nil); return }
        do {
            guard let bundle = Bundle(url: bundledSaverURL), bundle.load(),
                  let saverType = bundle.principalClass as? NSView.Type else { throw OrbitError.unavailable("Не удалось загрузить заставку.") }
            saverBundle = bundle
            // ScreenSaverView's designated initializer is used through a helper in SaverPreview.swift.
            let view = try instantiateSaver(saverType, frame: NSRect(x: 0, y: 0, width: 960, height: 600))
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "glph — просмотр заставки"
            window.tabbingMode = .disallowed
            window.isReleasedWhenClosed = false; window.delegate = self
            view.autoresizingMask = [.width, .height]; window.contentView = view
            saverPreviewView = view; saverPreviewWindow = window
            window.center(); window.makeKeyAndOrderFront(nil)
            startSaver(view)
            refreshPlayback()
        } catch { present(error) }
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === saverPreviewWindow {
            if let view = saverPreviewView { stopSaver(view) }
            saverPreviewWindow?.contentView = nil
            saverPreviewView = nil; saverPreviewWindow = nil
            refreshPlayback()
        }
    }

    private func present(_ error: Error) {
        let alert = NSAlert(error: error); alert.runModal()
    }

    private func writeDiagnostics() {
        guard let path = diagnosticPath else { return }
        var views: [[String: Any]] = []
        for (i, window) in ([settingsWindow!] + desktops).enumerated() {
            let view = i == 0 ? preview! : window.contentView as! OrbitMetalView
            views.append(["role": i == 0 ? "preview" : "wallpaper", "frames": view.renderer.frameCount,
                          "requests": view.drawRequests, "callbacks": view.renderer.drawCallbacks, "missingDrawables": view.renderer.missingDrawables,
                          "paused": view.animationPaused, "visible": window.occlusionState.contains(.visible),
                          "glyphs": view.renderer.lastGlyphCount, "cpuEncodeMs": view.renderer.cpuMilliseconds,
                          "fps": view.preferredFramesPerSecond, "width": view.drawableSize.width, "height": view.drawableSize.height,
                          "backingWidth": view.convertToBacking(view.bounds).width,
                          "backingHeight": view.convertToBacking(view.bounds).height,
                          "cellPixelWidth": view.renderer.atlasCell.x, "cellPixelHeight": view.renderer.atlasCell.y])
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["views": views, "sleep": asleep, "locked": locked, "saver": saverActive,
                                                                 "uptime": ProcessInfo.processInfo.systemUptime], options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
