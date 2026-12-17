import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView {
            GeneralSettingsView(model: model)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            WordsSettingsView(model: model)
                .tabItem {
                    Label("Words", systemImage: "character.book.closed")
                }

            AppRulesView(model: model)
                .tabItem {
                    Label("Apps", systemImage: "app.badge.checkmark")
                }

            AboutSettingsView(model: model)
                .tabItem {
                    Label("About", systemImage: "info.circle")
                }
        }
        .frame(width: 520, height: 460)
        .onAppear {
            model.refreshOnSettingsOpen()
        }
        .background(SettingsWindowLifecycle(onBecomeKey: { model.refreshOnSettingsOpen() }))
    }
}

private struct SettingsWindowLifecycle: NSViewRepresentable {
    let onBecomeKey: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onBecomeKey: onBecomeKey)
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        context.coordinator.onBecomeKey = onBecomeKey
        if let window = nsView.window {
            context.coordinator.attach(to: window)
        }
    }

    static func dismantleNSView(_ nsView: ObserverView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ObserverView: NSView {
        weak var coordinator: Coordinator?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                coordinator?.detach()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                coordinator?.attach(to: window)
            }
        }
    }

    final class Coordinator {
        var onBecomeKey: @MainActor () -> Void
        private weak var attachedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []
        private var pendingHideTask: Task<Void, Never>?

        init(onBecomeKey: @escaping @MainActor () -> Void) {
            self.onBecomeKey = onBecomeKey
        }

        func attach(to window: NSWindow) {
            showInDock()
            if attachedWindow === window && !observers.isEmpty {
                return
            }
            detach()
            attachedWindow = window

            let center = NotificationCenter.default
            let becomeKey = center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.showInDock()
                    self?.onBecomeKey()
                }
            }
            let willClose = center.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleHideFromDock()
                }
            }
            observers = [becomeKey, willClose]
        }

        func detach() {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers.removeAll()
            attachedWindow = nil
        }

        private func showInDock() {
            pendingHideTask?.cancel()
            pendingHideTask = nil
            if NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
            }
        }

        private func scheduleHideFromDock() {
            pendingHideTask?.cancel()
            pendingHideTask = Task { @MainActor in
                await Task.yield()
                guard !Task.isCancelled else { return }
                let hasVisibleNormalWindow = NSApp.windows.contains { window in
                    window.isVisible && !(window is NSPanel) && window.level == .normal
                }
                if !hasVisibleNormalWindow && NSApp.activationPolicy() != .accessory {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }
}
