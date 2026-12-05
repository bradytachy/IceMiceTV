import AppKit

// Build with Sources/BrandBadge.swift. Uses the original bundled mascot without a live feed.
@main struct BrandBadgeChecks {
    static func main() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let image = NSImage(contentsOf: source.appendingPathComponent("Resources/web/mascot.png"))!
        let badge = BrandBadge(mascot: image, compact: false)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 480))
        let content = NSView(frame: container.bounds)
        content.autoresizingMask = [.width, .height]
        container.addSubview(content)
        badge.pinOverContent(in: container)
        for style in [BrandBadge.Style.header, .compact, .gutter, .compact, .header] {
            container.frame.size = style != .header ? NSSize(width: 2048, height: 1286) : NSSize(width: 720, height: 480)
            badge.style = style
            container.layoutSubtreeIfNeeded()
            precondition(content.frame == container.bounds)
            precondition(badge.frame.size == badge.intrinsicContentSize)
            precondition(badge.frame.minX == 12 && container.bounds.maxY - badge.frame.maxY == 7)
            precondition(badge.frame.width <= (style == .header ? 240 : 210))
            if style == .gutter {
                precondition(badge.frame.height > 100 && badge.frame == badge.gutterFrame(in: container))
            } else {
                precondition(badge.frame.height <= 40 && badge.frame.height >= 32)
            }
            precondition(container.hitTest(NSPoint(x: badge.frame.midX, y: badge.frame.midY)) === content)
            precondition(badge.accessibilityLabel()?.contains("IceMiceTV by BR4DY") == true)

            // Draw the real badge into an offscreen bitmap and check each part of the lockup.
            let width = Int(badge.bounds.width), height = Int(badge.bounds.height)
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)!
            let context = NSGraphicsContext(bitmapImageRep: bitmap)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            badge.draw(badge.bounds)
            NSGraphicsContext.restoreGraphicsState()
            var teal = 0, white = 0, amber = 0
            for y in 0..<height {
                for x in 0..<width {
                    let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                    guard color.alphaComponent > 0.7 else { continue }
                    let r = color.redComponent, g = color.greenComponent, b = color.blueComponent
                    if (style == .gutter || x < 38) && g > 0.28 && g > r + 0.15 && b > r + 0.1 { teal += 1 }
                    if x > 45 && r > 0.88 && g > 0.88 && b > 0.88 { white += 1 }
                    if x > width / 2 && r > 0.85 && g > 0.57 && b < 0.6 { amber += 1 }
                }
            }
            precondition(teal > 5 && white > 40 && amber > 8, "Mascot, wordmark or byline failed to draw")
            if style == .gutter { precondition(teal > 150, "Gutter must show the larger mascot") }
        }
        print("PASS · windowed and fullscreen mascot, wordmark and byline render and allow player clicks")
    }
}
