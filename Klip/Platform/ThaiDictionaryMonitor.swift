import Foundation
import Observation

@MainActor
@Observable
final class ThaiDictionaryMonitor {
    private(set) var isAvailable: Bool = true

    private let checker: (@Sendable () -> Bool)?
    private let pollInterval: Duration
    private let maxPollAttempts: Int
    @ObservationIgnored nonisolated(unsafe) private var refreshTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var pollTask: Task<Void, Never>?
    private var needsAnotherRefresh = false
    private var pollExhausted = false
    private var relay: MainActorNotificationRelay?

    init(
        checker: (@Sendable () -> Bool)?,
        pollInterval: Duration,
        maxPollAttempts: Int
    ) {
        self.checker = checker
        self.pollInterval = pollInterval
        self.maxPollAttempts = max(1, maxPollAttempts)
    }

    func start(initialCheck: (@Sendable () -> Bool)? = nil) {
        guard checker != nil else { return }
        if relay == nil {
            relay = MainActorNotificationRelay(
                names: [Notification.Name("DCSActiveDictionariesChangedNotification")]
            ) { [weak self] in
                self?.refresh()
            }
        }
        if let initialCheck {
            refreshTask?.cancel()
            refreshTask = Task { [weak self] in
                let ready = await Task.detached(priority: .utility) {
                    initialCheck()
                }.value
                guard !Task.isCancelled, let self else { return }
                self.finishRefresh(ready)
            }
        } else {
            refresh()
        }
    }

    func refresh() {
        refresh(coalesceIfRunning: true)
    }

    func refreshIfUnavailable() {
        if !isAvailable {
            refresh()
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        needsAnotherRefresh = false
        pollExhausted = false
        pollTask?.cancel()
        pollTask = nil
    }

    deinit {
        refreshTask?.cancel()
        pollTask?.cancel()
    }

    private func refresh(coalesceIfRunning: Bool) {
        guard let checker else { return }
        if refreshTask != nil {
            if coalesceIfRunning {
                needsAnotherRefresh = true
            }
            return
        }
        refreshTask = Task { [weak self] in
            let available = await Task.detached(priority: .utility) {
                checker()
            }.value
            guard !Task.isCancelled, let self else { return }
            self.finishRefresh(available)
        }
    }

    private func finishRefresh(_ available: Bool) {
        refreshTask = nil
        applyAvailability(available)
        if needsAnotherRefresh {
            needsAnotherRefresh = false
            refresh(coalesceIfRunning: true)
        }
    }

    private func applyAvailability(_ available: Bool) {
        isAvailable = available
        if available {
            pollTask?.cancel()
            pollTask = nil
            pollExhausted = false
        } else {
            startPollingIfNeeded()
        }
    }

    private func startPollingIfNeeded() {
        guard checker != nil, pollTask == nil, !pollExhausted else { return }
        let interval = pollInterval
        let maxAttempts = maxPollAttempts
        pollTask = Task { [weak self] in
            for _ in 0..<maxAttempts {
                guard !Task.isCancelled else { break }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, !self.isAvailable else { break }
                self.refresh(coalesceIfRunning: false)
            }
            if !Task.isCancelled, let self {
                if !self.isAvailable {
                    self.pollExhausted = true
                }
                self.pollTask = nil
            }
        }
    }
}
