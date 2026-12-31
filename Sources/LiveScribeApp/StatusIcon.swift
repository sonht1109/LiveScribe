import AppKit

/// The icons that show that the app listens.
enum StatusIcon {
    /// The app icon with a red background and white waves. The sizes are the same as in `AppIcon.icns`.
    static let dockListening = NSImage(size: NSSize(width: 256, height: 256), flipped: true) { _ in
        let shape = NSBezierPath(roundedRect: NSRect(x: 25, y: 25, width: 206, height: 206), xRadius: 46, yRadius: 46)
        NSGradient(
            starting: NSColor(srgbRed: 1, green: 0.36, blue: 0.32, alpha: 1),
            ending: NSColor(srgbRed: 0.8, green: 0.08, blue: 0.14, alpha: 1))?.draw(in: shape, angle: 90)

        func bar(_ rect: NSRect, _ alpha: CGFloat = 1) {
            let radius = min(rect.width, rect.height) / 2
            NSColor.white.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
        for (index, height) in [27.0, 57, 84, 47, 72, 38, 19].enumerated() {
            bar(NSRect(x: 67 + 18.4 * Double(index), y: 103 - height / 2, width: 11.5, height: height))
        }
        bar(NSRect(x: 67, y: 162, width: 122, height: 12))
        bar(NSRect(x: 67, y: 184, width: 77, height: 12), 0.6)
        return true
    }

    static let menuBar = symbol("waveform", color: nil)
    static let menuBarListening = symbol("waveform.circle.fill", color: .systemRed)

    private static func symbol(_ name: String, color: NSColor?) -> NSImage {
        var configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        if let color { configuration = configuration.applying(.init(paletteColors: [.white, color])) }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) ?? NSImage()
        // macOS removes the color of a template.
        image.isTemplate = color == nil
        return image
    }
}
