import AppKit
import SwiftUI

@MainActor
final class ConversionPopupController {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<ConversionPopupView>?
    private var dismissTask: Task<Void, Never>?
    private var displayGeneration: UInt64 = 0

    func show(_ summary: FixSummary, hotkeyDisplay: String) {
        dismissTask?.cancel()
        displayGeneration &+= 1
        let gen = displayGeneration

        let content = ConversionPopupView(summary: summary, hotkeyDisplay: hotkeyDisplay)
        let panel = ensurePanel(rootView: content)

        if let hostingView {
            hostingView.rootView = content
            hostingView.layoutSubtreeIfNeeded()
        }

        let targetSize = hostingView?.fittingSize ?? NSSize(width: 280, height: 54)
        let screen = activeScreen()
        let origin = panelOrigin(for: targetSize, on: screen)
        let targetFrame = NSRect(origin: origin, size: targetSize)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if !panel.isVisible {
            panel.alphaValue = 0
            if reduceMotion {
                panel.setFrame(targetFrame, display: true)
            } else {
                panel.setFrame(NSRect(x: origin.x, y: origin.y - 4, width: targetSize.width, height: targetSize.height), display: true)
            }
            panel.orderFrontRegardless()
        } else {
            panel.setFrame(targetFrame, display: true)
            panel.orderFrontRegardless()
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            if !reduceMotion {
                panel.animator().setFrame(targetFrame, display: true)
            }
        }

        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled, let self, let panel = self.panel, self.displayGeneration == gen else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.11
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    if self.displayGeneration == gen {
                        panel.orderOut(nil)
                    }
                }
            })
        }
    }

    private func ensurePanel(rootView: ConversionPopupView) -> NSPanel {
        if let panel {
            return panel
        }
        let hosting = NSHostingView(rootView: rootView)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 54),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.level = .statusBar
        // Never intercept clicks or keyboard focus while the user is typing.
        newPanel.ignoresMouseEvents = true
        newPanel.hidesOnDeactivate = false
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        newPanel.contentView = hosting

        self.hostingView = hosting
        self.panel = newPanel
        return newPanel
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
    }

    private func panelOrigin(for size: NSSize, on screen: NSScreen?) -> NSPoint {
        guard let visible = screen?.visibleFrame else {
            return NSPoint(x: 200, y: 600)
        }
        let x = visible.midX - (size.width / 2)
        let y = visible.maxY - size.height - 18
        return NSPoint(x: x, y: y)
    }
}

private struct ConversionPopupView: View {
    let summary: FixSummary
    let hotkeyDisplay: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.title3.weight(.semibold))
                .foregroundStyle(iconColor)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(truncated(summary.original))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Image(systemName: summary.reverted ? "arrow.uturn.backward" : "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)

                    Text(truncated(summary.replacement))
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(summary.targetLayout.script == .thai ? "TH" : "EN")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(iconColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(iconColor)
                }
                .font(.system(size: 13))

                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.primary.opacity(0.14), lineWidth: 0.5)
        )
    }

    private var iconName: String {
        if summary.reverted {
            return "arrow.uturn.backward.circle.fill"
        }
        if summary.kind == .typoCorrection {
            return "sparkles"
        }
        return summary.origin == .auto ? "arrow.left.arrow.right.circle.fill" : "keyboard"
    }

    private var iconColor: Color {
        if summary.reverted {
            return .orange
        }
        return summary.origin == .auto ? .green : .accentColor
    }

    private var subtitleText: String {
        if summary.reverted {
            if summary.ignoreChange == .learned {
                return "Reverted & ignored · \(hotkeyDisplay) to switch"
            }
            return "Reverted · \(hotkeyDisplay) to switch"
        }
        if summary.origin == .auto {
            let prefix = summary.kind == .typoCorrection ? "Typo fixed" : "Auto-fixed"
            return "\(prefix) · \(hotkeyDisplay) to revert"
        }
        if summary.ignoreChange == .unlearned {
            return "Switched & unignored · \(hotkeyDisplay) to toggle"
        }
        return "Switched · \(hotkeyDisplay) to toggle"
    }

    private func truncated(_ text: String) -> String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ")
        if singleLine.count <= 22 {
            return singleLine
        }
        return String(singleLine.prefix(21)) + "…"
    }
}
