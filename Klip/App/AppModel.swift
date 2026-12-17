import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    enum EngineStatus: Equatable {
        case needsAccessibility
        case starting
        case running
        case suspended(SuspendReason)
        case failed(String)

        var label: String {
            switch self {
            case .needsAccessibility: return "Needs Permission"
            case .starting: return "Starting…"
            case .running: return "Active"
            case .suspended(.secureInput): return "Paused in Password Field"
            case .suspended(.appExcluded): return "Off in Current App"
            case .suspended(.unsupportedLayout): return "Unsupported Keyboard Layout"
            case .failed(let message): return "Error: \(message)"
            }
        }

        var symbolName: String {
            switch self {
            case .running: return "keyboard"
            case .starting: return "keyboard.badge.ellipsis"
            case .needsAccessibility, .failed: return "exclamationmark.triangle"
            case .suspended(.secureInput): return "lock.fill"
            case .suspended(.appExcluded), .suspended(.unsupportedLayout): return "pause.circle"
            }
        }
    }

    typealias EngineFactory = @MainActor (
        _ settings: KlipSettings,
        _ lexicon: any Lexicon,
        _ segmenter: any WordSegmenter,
        _ frontmost: AppIdentity?,
        _ activeLayout: LayoutID?
    ) -> any LiveEngineControlling

    nonisolated static let defaultEngineStartRetryDelays: [Duration] = [
        .milliseconds(200),
        .milliseconds(400),
        .milliseconds(800),
        .milliseconds(1500),
    ]
    nonisolated static let defaultThaiDictionaryPollInterval: Duration = .seconds(3)
    nonisolated static let defaultThaiDictionaryMaxPollAttempts = 60

    let settings: SettingsStore
    let history = ConversionHistory(capacity: 50)
    let permissions: PermissionMonitor
    let inputSources = InputSourceController()
    let frontmostApps = FrontmostAppObserver()
    let loginItem = LoginItemController()
    let updater = UpdateChecker()
    let lexicon = DictionaryServicesLexicon.shared
    let segmenter = NLWordSegmenter()

    private(set) var status: EngineStatus = .needsAccessibility
    private(set) var isThaiDictionaryAvailable: Bool = true
    private(set) var launchAtLogin: Bool = false

    private let selectionConverter = SelectionConverter()
    private let popup = ConversionPopupController()
    private let engineFactory: EngineFactory
    private let engineStartRetryDelays: [Duration]
    private let thaiDictionaryChecker: (@Sendable () -> Bool)?
    private let thaiDictionaryPollInterval: Duration
    private let thaiDictionaryMaxPollAttempts: Int
    @ObservationIgnored nonisolated(unsafe) private var thaiDictionaryRefreshTask: Task<Void, Never>?
    private var needsAnotherThaiDictionaryRefresh = false
    private var thaiDictionaryPollExhausted = false
    @ObservationIgnored nonisolated(unsafe) private var thaiDictionaryPollTask: Task<Void, Never>?
    private var dictionaryRelay: DictionaryNotificationRelay?
    private var engine: (any LiveEngineControlling)?
    @ObservationIgnored nonisolated(unsafe) private var effectsTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var delayedLayoutRefreshTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var engineStartRetryTask: Task<Void, Never>?

    nonisolated static var isRunningUnderTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    var isRunningUnderTests: Bool {
        Self.isRunningUnderTests
    }

    var isThaiDictionaryReady: Bool {
        isThaiDictionaryAvailable
    }

    var isAutoFixActive: Bool {
        status == .running && settings.value.autoFixEnabled
    }

    var statusSummary: String {
        if status == .running && !settings.value.autoFixEnabled {
            return "Manual only · \(settings.value.convertHotkey.displayString)"
        }
        return status.label
    }

    var menuBarSymbolName: String {
        if status == .running && !settings.value.autoFixEnabled {
            return "pause.circle"
        }
        return status.symbolName
    }

    var availableUpdate: AvailableUpdate? {
        updater.availableUpdate
    }

    var hasAvailableUpdate: Bool {
        updater.hasAvailableUpdate
    }

    convenience init(startServices: Bool = true) {
        let startsServices = startServices
            && !Self.isRunningUnderTests
        self.init(
            startServices: startsServices,
            settings: SettingsStore(),
            permissions: PermissionMonitor(defaults: .standard),
            engineFactory: { settings, lexicon, segmenter, frontmost, activeLayout in
                LiveEngine(
                    settings: settings,
                    lexicon: lexicon,
                    segmenter: segmenter,
                    frontmost: frontmost,
                    activeLayout: activeLayout
                )
            }
        )
    }

    init(
        startServices: Bool,
        settings: SettingsStore,
        permissions: PermissionMonitor,
        engineFactory: @escaping EngineFactory,
        engineStartRetryDelays: [Duration] = AppModel.defaultEngineStartRetryDelays,
        thaiDictionaryChecker: (@Sendable () -> Bool)? = nil,
        thaiDictionaryPollInterval: Duration = AppModel.defaultThaiDictionaryPollInterval,
        thaiDictionaryMaxPollAttempts: Int = AppModel.defaultThaiDictionaryMaxPollAttempts
    ) {
        self.settings = settings
        self.permissions = permissions
        self.engineFactory = engineFactory
        self.engineStartRetryDelays = engineStartRetryDelays
        self.thaiDictionaryPollInterval = thaiDictionaryPollInterval
        self.thaiDictionaryMaxPollAttempts = max(1, thaiDictionaryMaxPollAttempts)
        self.launchAtLogin = loginItem.isEnabled

        guard startServices else {
            self.thaiDictionaryChecker = thaiDictionaryChecker
            return
        }
        if let thaiDictionaryChecker {
            self.thaiDictionaryChecker = thaiDictionaryChecker
        } else if !Self.isRunningUnderTests {
            self.thaiDictionaryChecker = { DictionaryServicesLexicon.shared.refreshThaiDictionaryAvailability() }
        } else {
            self.thaiDictionaryChecker = nil
        }

        settings.onChange = { [weak self] newSettings in
            self?.engine?.update(settings: newSettings)
            self?.updater.setAutomaticChecksEnabled(newSettings.automaticallyCheckForUpdates)
            self?.refreshPassiveStatus()
        }

        frontmostApps.observeChanges { [weak self] app in
            guard let self else { return }
            self.engine?.update(frontmost: app)
            self.refreshInputSourceFromSystem()
            self.scheduleDelayedInputSourceRefresh(milliseconds: 60)
            if !self.isThaiDictionaryAvailable {
                self.refreshThaiDictionaryAvailability()
            }
        }

        inputSources.observeChanges { [weak self] layout in
            guard let self else { return }
            self.engine?.update(activeLayout: layout)
            self.engine?.notifyInputSourceSwitched()
            self.refreshPassiveStatus()
        }

        permissions.observeChanges { [weak self] granted in
            guard let self else { return }
            if granted {
                self.startEngine()
            } else {
                self.stopEngine()
                self.bootEngineOrPollPermissions()
            }
        }

        if self.thaiDictionaryChecker != nil {
            dictionaryRelay = DictionaryNotificationRelay { [weak self] in
                self?.refreshThaiDictionaryAvailability()
            }
            if thaiDictionaryChecker == nil {
                thaiDictionaryRefreshTask = Task { [weak self] in
                    let thaiReady = await Task.detached(priority: .utility) {
                        let lex = DictionaryServicesLexicon.shared
                        lex.warmUp()
                        return lex.isThaiDictionaryAvailable
                    }.value
                    guard !Task.isCancelled, let self else { return }
                    self.finishThaiDictionaryRefresh(thaiReady)
                }
            } else {
                refreshThaiDictionaryAvailability()
            }
        }

        if !Self.isRunningUnderTests {
            updater.start(automaticallyChecksForUpdates: settings.value.automaticallyCheckForUpdates)
        }
        bootEngineOrPollPermissions()
    }

    func bootEngineOrPollPermissions() {
        if !refreshPermissionAndStartEngine() {
            status = .needsAccessibility
            permissions.startPollingUntilGranted()
        }
    }

    func startEngine() {
        startEngine(retryIndex: 0)
    }

    private func refreshPermissionAndStartEngine() -> Bool {
        let wasAlreadyGranted = permissions.isAccessibilityGranted
        permissions.refresh()
        guard permissions.isAccessibilityGranted else { return false }
        if wasAlreadyGranted && engine == nil && engineStartRetryTask == nil {
            startEngine()
        }
        return true
    }

    private func startEngine(retryIndex: Int) {
        guard permissions.isAccessibilityGranted else {
            status = .needsAccessibility
            return
        }
        guard engine == nil else {
            refreshPassiveStatus()
            return
        }
        guard engineStartRetryTask == nil else {
            status = .starting
            return
        }

        status = .starting
        let live = engineFactory(
            settings.value,
            lexicon,
            segmenter,
            frontmostApps.current,
            inputSources.currentLayout
        )
        live.onObservedLayout = { [weak self] layout in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inputSources.syncObserved(layout)
                self.refreshPassiveStatus()
            }
        }

        do {
            try live.start()
            self.engine = live
            refreshPassiveStatus()
            listenToEffects(from: live)
        } catch {
            permissions.refresh()
            guard permissions.isAccessibilityGranted else {
                status = .needsAccessibility
                permissions.startPollingUntilGranted()
                return
            }

            if retryIndex < engineStartRetryDelays.count {
                status = .starting
                let delay = engineStartRetryDelays[retryIndex]
                engineStartRetryTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled, let self else { return }
                    self.engineStartRetryTask = nil
                    self.startEngine(retryIndex: retryIndex + 1)
                }
            } else {
                status = .failed(error.localizedDescription)
            }
        }
    }

    func refreshOnMenuBarOpen() {
        frontmostApps.refresh()
        if !refreshPermissionAndStartEngine() {
            stopEngine()
            bootEngineOrPollPermissions()
        }
        refreshInputSourceFromSystem()
        if !isThaiDictionaryAvailable {
            refreshThaiDictionaryAvailability()
        }
    }

    func refreshOnSettingsOpen() {
        if !isThaiDictionaryAvailable {
            refreshThaiDictionaryAvailability()
        }
    }

    func restartEngine() {
        stopEngine()
        bootEngineOrPollPermissions()
        refreshThaiDictionaryAvailability()
    }

    func stopEngine() {
        engineStartRetryTask?.cancel()
        engineStartRetryTask = nil
        delayedLayoutRefreshTask?.cancel()
        delayedLayoutRefreshTask = nil
        effectsTask?.cancel()
        effectsTask = nil
        thaiDictionaryRefreshTask?.cancel()
        thaiDictionaryRefreshTask = nil
        needsAnotherThaiDictionaryRefresh = false
        thaiDictionaryPollExhausted = false
        thaiDictionaryPollTask?.cancel()
        thaiDictionaryPollTask = nil
        engine?.stop()
        engine = nil
    }

    deinit {
        engineStartRetryTask?.cancel()
        delayedLayoutRefreshTask?.cancel()
        effectsTask?.cancel()
        thaiDictionaryRefreshTask?.cancel()
        thaiDictionaryPollTask?.cancel()
    }

    private func refreshInputSourceFromSystem() {
        inputSources.refresh()
        engine?.update(activeLayout: inputSources.currentLayout)
        refreshPassiveStatus()
    }

    private func scheduleDelayedInputSourceRefresh(milliseconds: Int) {
        delayedLayoutRefreshTask?.cancel()
        delayedLayoutRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            guard !Task.isCancelled, let self else { return }
            self.refreshInputSourceFromSystem()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if loginItem.setEnabled(enabled) {
            launchAtLogin = loginItem.isEnabled
        }
    }

    func ignoreWord(_ text: String, learned: Bool = false) {
        settings.mutate { $0.ignoreList.add(text, learned: learned) }
    }

    func removeIgnoredWord(_ text: String) {
        settings.mutate { $0.ignoreList.remove(text) }
    }

    @discardableResult
    func addCustomWords(
        from rawInput: String
    ) -> (added: [CustomDictionary.Entry], rejected: [(token: String, error: CustomDictionary.ValidationError)]) {
        var outcome: (added: [CustomDictionary.Entry], rejected: [(token: String, error: CustomDictionary.ValidationError)]) = ([], [])
        settings.mutate { cfg in
            outcome = cfg.customDictionary.addBulk(rawInput)
            for entry in outcome.added {
                cfg.ignoreList.remove(entry.text)
            }
        }
        return outcome
    }

    func removeCustomWord(_ entry: CustomDictionary.Entry) {
        settings.mutate { $0.customDictionary.remove(entry.text, script: entry.script) }
    }

    func clearCustomDictionary() {
        settings.mutate { $0.customDictionary.removeAll() }
    }

    func canAddToCustomDictionary(_ text: String) -> Bool {
        if case .success = CustomDictionary.validate(text) {
            return true
        }
        return false
    }

    func isInCustomDictionary(_ text: String) -> Bool {
        guard case .success(let validated) = CustomDictionary.validate(text) else {
            return false
        }
        return settings.value.customDictionary.contains(validated.displayText, script: validated.script)
    }

    func setAutomation(_ automation: Automation, for app: AppIdentity) {
        guard let bundleID = app.bundleID else { return }
        settings.mutate { cfg in
            if let idx = cfg.appRules.firstIndex(where: { $0.bundleID == bundleID }) {
                if automation == .auto {
                    cfg.appRules.remove(at: idx)
                } else {
                    cfg.appRules[idx].automation = automation
                }
            } else if automation != .auto {
                cfg.appRules.append(AppRule(bundleID: bundleID, displayName: app.name, automation: automation))
            }
        }
        refreshPassiveStatus()
    }

    func previewPopup() {
        let sample = FixSummary(
            original: "l;ylfu",
            replacement: "สวัสดี",
            sourceLayout: .latinQWERTY,
            targetLayout: settings.value.layoutPair.thai,
            origin: .auto
        )
        popup.show(sample, hotkeyDisplay: settings.value.convertHotkey.displayString)
    }

    func toggleManualOnlyForFrontmostApp() {
        guard let app = frontmostApps.lastExternalApp ?? frontmostApps.current,
              let bundleID = app.bundleID,
              bundleID != Bundle.main.bundleIdentifier else { return }
        let current = settings.value.automation(for: bundleID)
        let next: Automation = (current == .auto) ? .manualOnly : .auto
        setAutomation(next, for: app)
    }

    private func listenToEffects(from live: any LiveEngineControlling) {
        effectsTask?.cancel()
        effectsTask = Task { [weak self] in
            for await effect in live.sideEffects {
                guard let self, !Task.isCancelled else { break }
                await self.handle(effect)
            }
        }
    }

    private func handle(_ effect: SessionSideEffect) async {
        switch effect {
        case .selectInputSource(let layout):
            if settings.value.switchInputSourceAfterFix {
                if !inputSources.select(layout) {
                    engine?.notifyInputSourceSwitched()
                } else {
                    // DistributedNotification arrives slightly asynchronously; release hold cleanly if delayed.
                    Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(30))
                        self?.engine?.notifyInputSourceSwitched()
                    }
                }
            } else {
                engine?.notifyInputSourceSwitched()
            }

        case .learnIgnore(let text):
            settings.mutate { $0.ignoreList.add(text, learned: true) }

        case .convertSelection:
            let appName = frontmostApps.current?.name
            let (outcome, targetLayout) = await selectionConverter.convertSelection(
                pair: settings.value.layoutPair,
                appName: appName
            )
            switch outcome {
            case .convertedViaAX(let rawSummary):
                let summary = finalizeSelectionSummary(rawSummary, appName: appName)
                if settings.value.showConversionPopup && !isRunningUnderTests {
                    popup.show(summary, hotkeyDisplay: settings.value.convertHotkey.displayString)
                }
                if settings.value.switchInputSourceAfterFix, let targetLayout {
                    _ = inputSources.select(targetLayout)
                }
            case .convertedViaCaretAX(let rawSummary), .convertedViaPaste(let rawSummary):
                let summary = finalizeSelectionSummary(rawSummary, appName: appName)
                engine?.seedPastedConversion(
                    original: rawSummary.original,
                    replacement: rawSummary.replacement,
                    sourceLayout: rawSummary.sourceLayout,
                    targetLayout: rawSummary.targetLayout
                )
                if settings.value.showConversionPopup && !isRunningUnderTests {
                    popup.show(summary, hotkeyDisplay: settings.value.convertHotkey.displayString)
                }
                if settings.value.switchInputSourceAfterFix, let targetLayout {
                    _ = inputSources.select(targetLayout)
                }
            case .nothingSelected:
                break
            }

        case .report(let report):
            history.record(report, frontmostAppName: frontmostApps.current?.name)
            switch report {
            case .autoFixed(let summary), .manualConverted(let summary), .reverted(let summary):
                if settings.value.showConversionPopup && !isRunningUnderTests {
                    popup.show(summary, hotkeyDisplay: settings.value.convertHotkey.displayString)
                }
                if engine != nil {
                    refreshPassiveStatus()
                }
            case .suspended(let reason):
                status = .suspended(reason)
            }
        }
    }

    private func finalizeSelectionSummary(_ summary: FixSummary, appName: String?) -> FixSummary {
        let origTrimmed = summary.original.trimmingCharacters(in: .whitespacesAndNewlines)
        let repTrimmed = summary.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        if let latest = history.items.first,
           latest.origin == .auto,
           !latest.reverted,
           Date().timeIntervalSince(latest.timestamp) <= 30,
           latest.replacement.trimmingCharacters(in: .whitespacesAndNewlines) == origTrimmed,
           latest.original.trimmingCharacters(in: .whitespacesAndNewlines) == repTrimmed {
            settings.mutate { $0.ignoreList.add(latest.original, learned: true) }
            let revertedSummary = FixSummary(
                id: summary.id,
                timestamp: summary.timestamp,
                original: summary.original,
                replacement: summary.replacement,
                sourceLayout: summary.sourceLayout,
                targetLayout: summary.targetLayout,
                origin: .auto,
                reverted: true,
                appName: appName,
                explanation: summary.explanation
            )
            history.record(.reverted(revertedSummary), frontmostAppName: appName)
            return revertedSummary
        }

        history.recordSelection(summary)
        return summary
    }

    private func refreshPassiveStatus() {
        guard permissions.isAccessibilityGranted else {
            status = .needsAccessibility
            return
        }
        guard engine != nil else {
            if engineStartRetryTask != nil {
                status = .starting
            } else if case .failed = status {
                return
            } else {
                startEngine()
            }
            return
        }
        if let bundleID = frontmostApps.current?.bundleID,
           settings.value.automation(for: bundleID) == .off {
            status = .suspended(.appExcluded)
            return
        }
        if inputSources.currentLayout == nil && !inputSources.availableLayouts.isEmpty {
            status = .suspended(.unsupportedLayout)
            return
        }
        status = .running
    }

    func refreshThaiDictionaryAvailability() {
        refreshThaiDictionaryAvailability(coalesceIfRunning: true)
    }

    private func refreshThaiDictionaryAvailability(coalesceIfRunning: Bool) {
        guard let checker = thaiDictionaryChecker else { return }
        if thaiDictionaryRefreshTask != nil {
            if coalesceIfRunning {
                needsAnotherThaiDictionaryRefresh = true
            }
            return
        }
        thaiDictionaryRefreshTask = Task { [weak self] in
            let available = await Task.detached(priority: .utility) {
                checker()
            }.value
            guard !Task.isCancelled, let self else { return }
            self.finishThaiDictionaryRefresh(available)
        }
    }

    private func finishThaiDictionaryRefresh(_ available: Bool) {
        thaiDictionaryRefreshTask = nil
        applyThaiDictionaryAvailability(available)
        if needsAnotherThaiDictionaryRefresh {
            needsAnotherThaiDictionaryRefresh = false
            refreshThaiDictionaryAvailability(coalesceIfRunning: true)
        }
    }

    private func applyThaiDictionaryAvailability(_ available: Bool) {
        isThaiDictionaryAvailable = available
        if available {
            thaiDictionaryPollTask?.cancel()
            thaiDictionaryPollTask = nil
            thaiDictionaryPollExhausted = false
        } else {
            startThaiDictionaryPollingIfNeeded()
        }
    }

    private func startThaiDictionaryPollingIfNeeded() {
        guard thaiDictionaryChecker != nil, thaiDictionaryPollTask == nil, !thaiDictionaryPollExhausted else { return }
        let interval = thaiDictionaryPollInterval
        let maxAttempts = thaiDictionaryMaxPollAttempts
        thaiDictionaryPollTask = Task { [weak self] in
            for _ in 0..<maxAttempts {
                guard !Task.isCancelled else { break }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, !self.isThaiDictionaryAvailable else { break }
                self.refreshThaiDictionaryAvailability(coalesceIfRunning: false)
            }
            if !Task.isCancelled, let self {
                if !self.isThaiDictionaryAvailable {
                    self.thaiDictionaryPollExhausted = true
                }
                self.thaiDictionaryPollTask = nil
            }
        }
    }
}

nonisolated private final class DictionaryNotificationRelay: NSObject, @unchecked Sendable {
    private let handler: @MainActor @Sendable () -> Void

    init(handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleNotification(_:)),
            name: Notification.Name("DCSActiveDictionariesChangedNotification"),
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleNotification(_ notification: Notification) {
        let callback = handler
        Task { @MainActor in
            callback()
        }
    }
}
