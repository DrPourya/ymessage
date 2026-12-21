import AppKit
import SwiftUI

/// A small window over every app and Space that never takes the keyboard from the app in front.
final class FloatingPanel<Content: View>: NSPanel {
    init(content: Content) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        let host = FirstClickView(rootView: content)
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
    }

    override var canBecomeKey: Bool { false }

    var fittingSize: NSSize { contentView?.fittingSize ?? .zero }

    /// `topLeft` is in AppKit's bottom-up screen coordinates.
    func place(topLeft: NSPoint) {
        let size = fittingSize
        setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height), display: true)
    }
}

/// Buttons answer the first click although the window is never key.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension View {
    func panelCard() -> some View {
        liquidGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
            .environment(\.layoutDirection, .leftToRight)
    }
}
