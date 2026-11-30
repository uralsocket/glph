import AppKit

enum OrbitPalette {
    static let background = NSColor(srgbRed: 0.078, green: 0.078, blue: 0.082, alpha: 1)
    static let panel = NSColor(srgbRed: 0.098, green: 0.098, blue: 0.106, alpha: 1)
    static let primary = NSColor(srgbRed: 0.93, green: 0.93, blue: 0.93, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.63, green: 0.63, blue: 0.65, alpha: 1)
    static let muted = NSColor(srgbRed: 0.53, green: 0.53, blue: 0.55, alpha: 1)
    static let accent = NSColor(srgbRed: 0.84, green: 0.71, blue: 0.48, alpha: 1)
}

final class OrbitButton: NSButton {
    enum Treatment { case primary, secondary, quiet }
    var treatment: Treatment = .secondary { didSet { needsDisplay = true } }
    private var hovered = false
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        setButtonType(.momentaryPushIn)
        font = .systemFont(ofSize: 13, weight: .medium)
        focusRingType = .exterior
    }
    convenience init(title: String, treatment: Treatment = .secondary, target: AnyObject?, action: Selector) {
        self.init(frame: .zero)
        self.title = title; self.treatment = treatment; self.target = target; self.action = action
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    override var intrinsicContentSize: NSSize {
        NSSize(width: max(80, (title as NSString).size(withAttributes: [.font: font!]).width + 24), height: treatment == .primary ? 36 : treatment == .quiet ? 28 : 32)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        let fill: NSColor
        let ink: NSColor
        switch treatment {
        case .primary:
            fill = OrbitPalette.primary.withAlphaComponent(isHighlighted ? 0.78 : hovered ? 0.92 : 1)
            ink = OrbitPalette.background
        case .secondary:
            fill = NSColor(white: isHighlighted ? 0.20 : hovered ? 0.18 : 0.14, alpha: 1)
            ink = OrbitPalette.primary
        case .quiet:
            fill = hovered || isHighlighted ? NSColor(white: 0.16, alpha: 1) : .clear
            ink = OrbitPalette.secondary
        }
        fill.setFill(); path.fill()
        if treatment == .secondary { OrbitPalette.primary.withAlphaComponent(0.08).setStroke(); path.lineWidth = 1; path.stroke() }
        let attributes: [NSAttributedString.Key: Any] = [.font: font!, .foregroundColor: ink]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: NSPoint(x: (bounds.width-size.width)/2, y: (bounds.height-size.height)/2), withAttributes: attributes)
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }
}
