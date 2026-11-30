import AppKit

/// macOS samples the configured desktop image for its menu bar, not a desktop-level app window.
/// Keep the real desktop as dark as our canvas and restore its exact saved image/options on exit.
final class DesktopBackdrop {
    private struct Saved: Codable {
        let screenID: String
        let image: URL
        let options: Data
        let backup: URL?
    }
    private let directory: URL
    private let stateURL: URL
    private(set) var imageURL: URL
    private var saved: [String: Saved] = [:]
    private var pending: [String: URL] = [:]
    var hasPendingRestoration: Bool { !pending.isEmpty }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Orbiterm")
        stateURL = self.directory.appendingPathComponent("desktop-restore.json")
        imageURL = self.directory.appendingPathComponent("desktop-underlay.png")
        if let data = try? Data(contentsOf: stateURL), let records = try? JSONDecoder().decode([String: Saved].self, from: data) {
            saved = records
        }
    }

    private func identifier(_ screen: NSScreen) -> String {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? screen.localizedName
    }
    private func persist() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: stateURL, options: .atomic)
    }
    private func makeImage() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64*4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw OrbitError.unavailable("Не удалось подготовить подложку обоев.")
        }
        try data.write(to: imageURL, options: .atomic)
    }

    func apply(to screens: [NSScreen]) throws {
        try makeImage()
        let workspace = NSWorkspace.shared
        for screen in screens {
            let id = identifier(screen)
            let wasRestoring = pending.removeValue(forKey: id) != nil
            guard let current = workspace.desktopImageURL(for: screen) else {
                throw OrbitError.unavailable("Не удалось сохранить фон экрана \(screen.localizedName).")
            }
            if current.standardizedFileURL == imageURL.standardizedFileURL {
                if wasRestoring { try workspace.setDesktopImageURL(imageURL, for: screen, options: [.imageScaling: 1, .fillColor: NSColor.black]) }
                continue
            }
            let options = workspace.desktopImageOptions(for: screen) ?? [:]
            let rawOptions = Dictionary(uniqueKeysWithValues: options.map { ($0.key.rawValue, $0.value) })
            let data = try NSKeyedArchiver.archivedData(withRootObject: rawOptions, requiringSecureCoding: true)
            guard FileManager.default.fileExists(atPath: current.path) else {
                throw OrbitError.unavailable("Исходный фон экрана недоступен. Выберите доступное изображение в настройках обоев macOS.")
            }
            let backup = directory.appendingPathComponent("original-\(id)." + (current.pathExtension.isEmpty ? "img" : current.pathExtension))
            let temporary = directory.appendingPathComponent("backup-\(UUID().uuidString)." + current.pathExtension)
            try FileManager.default.copyItem(at: current, to: temporary)
            if FileManager.default.fileExists(atPath: backup.path) { try FileManager.default.removeItem(at: backup) }
            try FileManager.default.moveItem(at: temporary, to: backup)
            saved[id] = Saved(screenID: id, image: current, options: data, backup: backup)
            // Save recovery state before changing any system preference.
            try persist()
            try workspace.setDesktopImageURL(imageURL, for: screen, options: [
                .imageScaling: NSImageScaling.scaleAxesIndependently.rawValue,
                .allowClipping: true, .fillColor: NSColor.black
            ])
        }
    }

    func restore() throws {
        let workspace = NSWorkspace.shared
        for screen in NSScreen.screens {
            let id = identifier(screen)
            guard let original = saved[id] else { continue }
            let current = workspace.desktopImageURL(for: screen)?.standardizedFileURL
            if current == imageURL.standardizedFileURL || current == original.image.standardizedFileURL {
                let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSDictionary.self, NSString.self, NSNumber.self, NSColor.self], from: original.options) as? [String: Any] ?? [:]
                let options = Dictionary(uniqueKeysWithValues: decoded.map { (NSWorkspace.DesktopImageOptionKey(rawValue: $0.key), $0.value) })
                let target: URL
                if FileManager.default.fileExists(atPath: original.image.path) { target = original.image }
                else if let backup = original.backup, FileManager.default.fileExists(atPath: backup.path) { target = backup }
                else { throw OrbitError.unavailable("Не найдены исходный фон и его резервная копия.") }
                try workspace.setDesktopImageURL(target, for: screen, options: options)
                pending[id] = target
            } else {
                // Another image means the user changed the wallpaper independently.
                saved.removeValue(forKey: id)
            }
        }
        try persist()
        confirmRestoration()
    }

    func confirmRestoration() {
        var changed = false
        for screen in NSScreen.screens {
            let id = identifier(screen)
            if let target = pending[id], NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL == target.standardizedFileURL {
                pending.removeValue(forKey: id); saved.removeValue(forKey: id); changed = true
            }
        }
        if changed { try? persist() }
    }
}
