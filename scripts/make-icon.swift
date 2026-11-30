import AppKit
import CoreText
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                             colorSpaceName: .deviceRGB, bytesPerRow: 1024*4, bitsPerPixel: 32)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
NSColor(srgbRed: 0.055,green: 0.055,blue: 0.06,alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 24,y: 24,width: 976,height: 976),xRadius: 218,yRadius: 218).fill()
let matrix = ["  ######  "," ##    ## ","##        ","##        ","##   #### ","##     ## "," ##    ## ","  ######  "]
let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 80,weight: .medium),
    .foregroundColor: NSColor(srgbRed: 0.94,green: 0.94,blue: 0.94,alpha: 1)
]
for (y,row) in matrix.enumerated() {
    for (x,char) in row.enumerated() where char != " " {
        (String(char) as NSString).draw(at: NSPoint(x: 170+x*68,y: 748-y*80),withAttributes: attributes)
    }
}
NSColor(srgbRed: 0.94,green: 0.94,blue: 0.94,alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 724,y: 166,width: 124,height: 26)).fill()
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png,properties: [:])!.write(to: destination)
