import AppKit
import SwiftUI

enum MenuBarIconRenderer {
    static let canvasSize = NSSize(width: 22, height: 18)

    static func badgedImage(symbolName: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return nil
        }

        let image = NSImage(size: canvasSize, flipped: false) { rect in
            let symbolSize = symbol.size
            let symbolOrigin = NSPoint(
                x: (rect.width - symbolSize.width) / 2,
                y: (rect.height - symbolSize.height) / 2
            )
            symbol.draw(
                in: NSRect(origin: symbolOrigin, size: symbolSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )

            let dotDiameter: CGFloat = 5.5
            let haloPadding: CGFloat = 1.5
            let dotRect = NSRect(
                x: rect.maxX - dotDiameter - 1.5,
                y: rect.maxY - dotDiameter - 1.5,
                width: dotDiameter,
                height: dotDiameter
            )
            let haloRect = dotRect.insetBy(dx: -haloPadding, dy: -haloPadding)

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSColor.black.setFill()
            NSBezierPath(ovalIn: haloRect).fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor.black.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            return true
        }
        image.isTemplate = true
        return image
    }
}

struct MenuBarIconView: View {
    let symbolName: String
    let showsUpdateBadge: Bool

    var body: some View {
        if showsUpdateBadge, let badged = MenuBarIconRenderer.badgedImage(symbolName: symbolName) {
            Image(nsImage: badged)
                .accessibilityLabel("Klip, update available")
        } else {
            Image(systemName: symbolName)
                .accessibilityLabel("Klip")
        }
    }
}
