import AppKit
import Foundation
import Observation
import Sparkle

@MainActor
protocol SparkleUpdaterDriver: AnyObject {
    var canCheckForUpdates: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    var lastUpdateCheckDate: Date? { get }

    func start()
    func checkForUpdates()
}

nonisolated struct SparkleDriverCallbacks: Sendable {
    var onCanCheckForUpdatesChange: @MainActor @Sendable (Bool) -> Void
    var onLastCheckDateChange: @MainActor @Sendable (Date?) -> Void
    var onFoundValidUpdate: @MainActor @Sendable (AvailableUpdate, Date?) -> Void
    var onDidNotFindUpdate: @MainActor @Sendable (Date?) -> Void
    var onDidFinishUpdateCycle: @MainActor @Sendable (UpdateCheckKind, UpdateCycleError?) -> Void
    var onWillFinishUpdateSession: @MainActor @Sendable () -> Void
}

private final class SparkleDelegateBridge: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private nonisolated let callbacks: SparkleDriverCallbacks

    init(callbacks: SparkleDriverCallbacks) {
        self.callbacks = callbacks
        super.init()
    }

    // MARK: - SPUStandardUserDriverDelegate

    nonisolated var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        // Never steal focus during background checks; Klip surfaces a menu bar badge and popover banner instead.
        false
    }

    nonisolated func standardUserDriverWillShowModalAlert() {
        MainActor.assumeIsolated {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        let available = Self.makeAvailableUpdate(from: update)
        MainActor.assumeIsolated {
            callbacks.onFoundValidUpdate(available, nil)
            if handleShowingUpdate {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            callbacks.onWillFinishUpdateSession()
        }
    }

    // MARK: - SPUUpdaterDelegate

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        callbacks.onFoundValidUpdate(Self.makeAvailableUpdate(from: item), updater.lastUpdateCheckDate)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        callbacks.onDidNotFindUpdate(updater.lastUpdateCheckDate)
    }

    func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: (any Error)?
    ) {
        callbacks.onLastCheckDateChange(updater.lastUpdateCheckDate)

        let kind: UpdateCheckKind = (updateCheck == .updates) ? .userInitiated : .background
        let mappedError: UpdateCycleError? = error.map { err in
            let nsError = err as NSError
            return UpdateCycleError.classify(
                domain: nsError.domain,
                code: nsError.code,
                description: nsError.localizedDescription
            )
        }
        callbacks.onDidFinishUpdateCycle(kind, mappedError)
    }

    nonisolated private static func makeAvailableUpdate(from item: SUAppcastItem) -> AvailableUpdate {
        AvailableUpdate(
            displayVersion: item.displayVersionString,
            buildVersion: item.versionString,
            infoURL: item.infoURL,
            publishedAt: item.date
        )
    }
}

@MainActor
private final class LiveSparkleUpdaterDriver: SparkleUpdaterDriver {
    private let bridge: SparkleDelegateBridge
    private let controller: SPUStandardUpdaterController
    private var observations: [NSKeyValueObservation] = []

    init(callbacks: SparkleDriverCallbacks) {
        let bridge = SparkleDelegateBridge(callbacks: callbacks)
        self.bridge = bridge
        self.controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: bridge,
            userDriverDelegate: bridge
        )

        let updater = controller.updater
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { observedUpdater, _ in
                Self.runOnMainActor {
                    callbacks.onCanCheckForUpdatesChange(observedUpdater.canCheckForUpdates)
                }
            },
            updater.observe(\.lastUpdateCheckDate, options: [.initial, .new]) { observedUpdater, _ in
                Self.runOnMainActor {
                    callbacks.onLastCheckDateChange(observedUpdater.lastUpdateCheckDate)
                }
            },
        ]
    }

    var canCheckForUpdates: Bool {
        controller.updater.canCheckForUpdates
    }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var lastUpdateCheckDate: Date? {
        controller.updater.lastUpdateCheckDate
    }

    func start() {
        controller.startUpdater()
    }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    nonisolated private static func runOnMainActor(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            Task { @MainActor in
                work()
            }
        }
    }
}

@MainActor
@Observable
final class UpdateChecker {
    static let repositoryURL = URL(string: "https://github.com/thrxpt/Klip")!
    static let releasesPageURL = URL(string: "https://github.com/thrxpt/Klip/releases")!

    private let currentVersionProvider: () -> String
    private let currentBuildProvider: () -> String
    private let driverFactory: (SparkleDriverCallbacks) -> any SparkleUpdaterDriver
    private let now: () -> Date

    private var driver: (any SparkleUpdaterDriver)?
    private var statusBeforeCheck: UpdateStatus = .idle

    private(set) var status: UpdateStatus
    private(set) var lastCheckedAt: Date?
    private(set) var canCheckForUpdates: Bool = false
    let isConfigured: Bool

    var currentVersionString: String {
        currentVersionProvider()
    }

    var currentBuildString: String {
        currentBuildProvider()
    }

    var currentVersion: AppVersion? {
        AppVersion(currentVersionString)
    }

    var formattedCurrentVersion: String {
        currentVersion?.description ?? currentVersionString
    }

    var isChecking: Bool {
        if case .checking = status { return true }
        return false
    }

    var availableUpdate: AvailableUpdate? {
        if case .updateAvailable(let update, _) = status {
            return update
        }
        return nil
    }

    var hasAvailableUpdate: Bool {
        availableUpdate != nil
    }

    convenience init(bundle: Bundle = .main, now: @escaping () -> Date = Date.init) {
        let info = bundle.infoDictionary ?? [:]
        self.init(
            currentVersionProvider: {
                bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
            },
            currentBuildProvider: {
                bundle.infoDictionary?["CFBundleVersion"] as? String ?? "1"
            },
            configurationResult: SparkleConfiguration.validate(infoDictionary: info),
            driverFactory: { callbacks in
                LiveSparkleUpdaterDriver(callbacks: callbacks)
            },
            now: now
        )
    }

    init(
        currentVersionProvider: @escaping () -> String,
        currentBuildProvider: @escaping () -> String,
        configurationResult: Result<SparkleConfiguration, SparkleConfigurationError>,
        driverFactory: @escaping (SparkleDriverCallbacks) -> any SparkleUpdaterDriver,
        now: @escaping () -> Date = Date.init
    ) {
        self.currentVersionProvider = currentVersionProvider
        self.currentBuildProvider = currentBuildProvider
        self.driverFactory = driverFactory
        self.now = now

        switch configurationResult {
        case .success:
            self.isConfigured = true
            self.status = .idle
        case .failure:
            self.isConfigured = false
            self.status = .notConfigured
        }
    }

    func start(automaticallyChecksForUpdates: Bool) {
        guard isConfigured, driver == nil else { return }

        let callbacks = SparkleDriverCallbacks(
            onCanCheckForUpdatesChange: { [weak self] canCheck in
                self?.canCheckForUpdates = canCheck
            },
            onLastCheckDateChange: { [weak self] date in
                if let date {
                    self?.lastCheckedAt = date
                }
            },
            onFoundValidUpdate: { [weak self] update, checkedAt in
                self?.handleFoundValidUpdate(update, checkedAt: checkedAt)
            },
            onDidNotFindUpdate: { [weak self] checkedAt in
                self?.handleDidNotFindUpdate(checkedAt: checkedAt)
            },
            onDidFinishUpdateCycle: { [weak self] kind, error in
                self?.handleDidFinishUpdateCycle(kind: kind, error: error)
            },
            onWillFinishUpdateSession: { [weak self] in
                self?.handleWillFinishUpdateSession()
            }
        )

        let createdDriver = driverFactory(callbacks)
        self.driver = createdDriver
        if createdDriver.automaticallyChecksForUpdates != automaticallyChecksForUpdates {
            createdDriver.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
        createdDriver.start()
        canCheckForUpdates = createdDriver.canCheckForUpdates
        if let lastDate = createdDriver.lastUpdateCheckDate {
            lastCheckedAt = lastDate
        }
    }

    func checkForUpdates() {
        guard isConfigured, canCheckForUpdates, let driver else { return }
        statusBeforeCheck = status
        if !hasAvailableUpdate {
            status = .checking
        }
        driver.checkForUpdates()
    }

    func setAutomaticChecksEnabled(_ enabled: Bool) {
        guard let driver, driver.automaticallyChecksForUpdates != enabled else { return }
        driver.automaticallyChecksForUpdates = enabled
    }

    private func handleFoundValidUpdate(_ update: AvailableUpdate, checkedAt: Date?) {
        let resolvedDate = checkedAt ?? now()
        lastCheckedAt = resolvedDate
        status = .updateAvailable(update, checkedAt: resolvedDate)
    }

    private func handleDidNotFindUpdate(checkedAt: Date?) {
        let resolvedDate = checkedAt ?? now()
        lastCheckedAt = resolvedDate
        status = .upToDate(current: formattedCurrentVersion, checkedAt: resolvedDate)
    }

    private func handleDidFinishUpdateCycle(kind: UpdateCheckKind, error: UpdateCycleError?) {
        let fallbackStatus = (statusBeforeCheck == .checking) ? .idle : statusBeforeCheck

        switch error {
        case .noUpdate:
            if case .checking = status {
                status = .upToDate(current: formattedCurrentVersion, checkedAt: lastCheckedAt ?? now())
            }
        case .canceled, nil:
            if case .checking = status {
                status = fallbackStatus
            }
        case .failed(let message):
            if kind == .userInitiated {
                status = .failed(message)
            } else if case .checking = status {
                status = fallbackStatus
            }
        }
    }

    private func handleWillFinishUpdateSession() {
        if case .updateAvailable = status {
            status = .idle
        }
    }
}
