import AppKit
import ScreenSaver

func instantiateSaver(_ type: NSView.Type, frame: NSRect) throws -> NSView {
    guard let type = type as? ScreenSaverView.Type, let view = type.init(frame: frame, isPreview: true) else {
        throw OrbitError.unavailable("Неверный модуль ScreenSaverView.")
    }
    return view
}
func startSaver(_ view: NSView) { (view as? ScreenSaverView)?.startAnimation() }
func stopSaver(_ view: NSView) { (view as? ScreenSaverView)?.stopAnimation() }
