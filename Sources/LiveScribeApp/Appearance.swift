import SwiftUI

/// The background of the main window.
enum Theme: String, CaseIterable, Identifiable {
    case solid, frosted, glass, clear

    var id: Self { self }

    static var hasGlass: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    static var available: [Theme] { allCases.filter { $0 != .glass || hasGlass } }
    static var standard: Theme { hasGlass ? .glass : .frosted }

    var title: String {
        switch self {
        case .solid: "Solid"
        case .frosted: "Frosted"
        case .glass: "Liquid Glass"
        case .clear: "Transparent"
        }
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }
    var title: String { rawValue.capitalized }

    /// `preferredColorScheme` does not always go back to the system value, so this uses AppKit.
    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

enum Accent: String, CaseIterable, Identifiable {
    case system, blue, purple, pink, orange, green, teal

    var id: Self { self }

    var color: Color {
        switch self {
        case .system: .accentColor
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .orange: .orange
        case .green: .green
        case .teal: .teal
        }
    }
}

struct ThemeBackground: View {
    let theme: Theme
    /// How much of the window color covers the things behind the window.
    let strength: Double

    var body: some View {
        let color = Color(nsColor: .textBackgroundColor)
        switch theme {
        case .solid: color
        case .frosted: BehindWindowBlur().overlay(color.opacity(strength))
        case .glass: GlassSheet().overlay(color.opacity(strength))
        // Nothing blurs the things behind this theme, so the text needs more color.
        case .clear: color.opacity(0.3 + 0.65 * strength)
        }
    }
}

private struct GlassSheet: View {
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular, in: Rectangle())
        } else {
            BehindWindowBlur()
        }
        #else
        BehindWindowBlur()
        #endif
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        // Keep the blur when a different app is active.
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension View {
    /// The surface of a control that floats above the transcript.
    @ViewBuilder func floatingSurface(cornerRadius: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            materialSurface(cornerRadius: cornerRadius)
        }
        #else
        materialSurface(cornerRadius: cornerRadius)
        #endif
    }

    private func materialSurface(cornerRadius: CGFloat) -> some View {
        background(.regularMaterial, in: .rect(cornerRadius: cornerRadius))
            .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.primary.opacity(0.12)) }
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}

/// Sets the window properties that SwiftUI does not have on macOS 14, and finds if the pointer is in the window.
struct WindowStyler: NSViewRepresentable {
    let onTop: Bool
    let theme: Theme
    let hideTitle: Bool
    let hideTitleBar: Bool
    @Binding var pointerInside: Bool

    func makeNSView(context: Context) -> StylerView { StylerView() }

    func updateNSView(_ view: StylerView, context: Context) {
        view.onPointer = { pointerInside = $0 }
        view.style = self
        // The view has no window before the first layout.
        DispatchQueue.main.async { view.apply() }
    }

    final class StylerView: NSView {
        var style: WindowStyler?
        var onPointer: (Bool) -> Void = { _ in }
        private var menuOpen = false
        private var titleObserver: NSKeyValueObservation?

        override init(frame: NSRect) {
            super.init(frame: frame)
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(menuBegan), name: NSMenu.didBeginTrackingNotification, object: nil)
            center.addObserver(self, selector: #selector(menuEnded), name: NSMenu.didEndTrackingNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        // A menu can be larger than the window. The controls must stay while the pointer is in the menu.
        @objc private func menuBegan() { menuOpen = true }
        @objc private func menuEnded() {
            menuOpen = false
            if let window { onPointer(window.frame.contains(NSEvent.mouseLocation)) }
        }

        func apply() {
            guard let window, let style else { return }
            window.level = style.onTop ? .floating : .normal
            // Show the window on all desktops, because the user works in other apps.
            if style.onTop {
                window.collectionBehavior.insert(.canJoinAllSpaces)
            } else {
                window.collectionBehavior.remove(.canJoinAllSpaces)
            }
            updateTitle(window)
            // SwiftUI shows the title again when it changes the toolbar.
            if titleObserver == nil {
                titleObserver = window.observe(\.titleVisibility) { [weak self] window, _ in
                    DispatchQueue.main.async { self?.updateTitle(window) }
                }
            }
            window.isOpaque = style.theme == .solid
            window.backgroundColor = style.theme == .solid ? .textBackgroundColor : .clear
            // On a transparent window, macOS also draws a shadow around each letter.
            window.hasShadow = style.theme != .clear
            let titleBar = window.standardWindowButton(.closeButton)?.superview?.superview
            titleBar?.animator().alphaValue = style.hideTitleBar ? 0 : 1
        }

        private func updateTitle(_ window: NSWindow) {
            guard let style else { return }
            let wanted: NSWindow.TitleVisibility = style.hideTitle ? .hidden : .visible
            if window.titleVisibility != wanted { window.titleVisibility = wanted }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { onPointer(true) }
        override func mouseExited(with event: NSEvent) { if !menuOpen { onPointer(false) } }
    }
}
