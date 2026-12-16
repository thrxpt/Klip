import AppKit
import Foundation
import Testing
@testable import Klip

@MainActor
private final class FakeSparkleUpdaterDriver: SparkleUpdaterDriver {
    var canCheckForUpdates: Bool
    var automaticallyChecksForUpdates: Bool
    var lastUpdateCheckDate: Date?
    let callbacks: SparkleDriverCallbacks

    private(set) var startCallCount = 0
    private(set) var checkForUpdatesCallCount = 0

    init(
        callbacks: SparkleDriverCallbacks,
        canCheckForUpdates: Bool = true,
        automaticallyChecksForUpdates: Bool = true,
        lastUpdateCheckDate: Date? = nil
    ) {
        self.callbacks = callbacks
        self.canCheckForUpdates = canCheckForUpdates
        self.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        self.lastUpdateCheckDate = lastUpdateCheckDate
    }

    func start() {
        startCallCount += 1
        callbacks.onCanCheckForUpdatesChange(canCheckForUpdates)
    }

    func checkForUpdates() {
        checkForUpdatesCallCount += 1
    }
}

struct UpdateCheckerTests {

    @Test func appVersionParsingAndComparison() {
        #expect(AppVersion("1.0") == AppVersion(major: 1, minor: 0, patch: 0))
        #expect(AppVersion("v1.2.3") == AppVersion(major: 1, minor: 2, patch: 3))
        #expect(AppVersion("V2.4.1+build.9") == AppVersion(major: 2, minor: 4, patch: 1))
        #expect(AppVersion("1.2.0-beta.1")?.description == "1.2.0-beta.1")

        #expect(AppVersion("") == nil)
        #expect(AppVersion("1") == nil)
        #expect(AppVersion("1.2.3.4") == nil)
        #expect(AppVersion("v1.2.x") == nil)
        #expect(AppVersion("1.0.0-") == nil)

        let ordered = [
            "0.9.0",
            "1.0.0-alpha.1",
            "1.0.0-alpha.2",
            "1.0.0-beta",
            "1.0",
            "1.0.1",
            "1.2.0",
            "2.0.0",
        ].compactMap(AppVersion.init)

        #expect(ordered.count == 8)
        for idx in 0..<(ordered.count - 1) {
            #expect(ordered[idx] < ordered[idx + 1])
        }
    }

    @Test func sparkleConfigurationValidation() {
        let validKey = Data(repeating: 0x2A, count: 32).base64EncodedString()
        let validInfo: [String: Any] = [
            "SUFeedURL": "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml",
            "SUPublicEDKey": validKey,
        ]
        let validResult = SparkleConfiguration.validate(infoDictionary: validInfo)
        #expect(validResult == .success(SparkleConfiguration(
            feedURL: URL(string: "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml")!,
            publicEDKey: validKey
        )))

        #expect(
            SparkleConfiguration.validate(infoDictionary: ["SUPublicEDKey": validKey])
                == .failure(.missingFeedURL)
        )
        #expect(
            SparkleConfiguration.validate(infoDictionary: [
                "SUFeedURL": "http://github.com/thrxpt/Klip/appcast.xml",
                "SUPublicEDKey": validKey,
            ]) == .failure(.insecureFeedURL("http://github.com/thrxpt/Klip/appcast.xml"))
        )
        #expect(
            SparkleConfiguration.validate(infoDictionary: [
                "SUFeedURL": "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml",
                "SUPublicEDKey": "",
            ]) == .failure(.missingPublicEDKey)
        )
        #expect(
            SparkleConfiguration.validate(infoDictionary: [
                "SUFeedURL": "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml",
                "SUPublicEDKey": "not-base64!",
            ]) == .failure(.invalidPublicEDKey)
        )
        #expect(
            SparkleConfiguration.validate(infoDictionary: [
                "SUFeedURL": "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml",
                "SUPublicEDKey": Data(repeating: 0x2A, count: 16).base64EncodedString(),
            ]) == .failure(.invalidPublicEDKey)
        )
    }

    @Test func availableUpdateFormatsDisplayTag() {
        let twoPart = AvailableUpdate(displayVersion: "1.2", buildVersion: "2", infoURL: nil, publishedAt: nil)
        #expect(twoPart.displayTag == "v1.2.0")

        let prefixed = AvailableUpdate(displayVersion: "v1.2.3", buildVersion: "3", infoURL: nil, publishedAt: nil)
        #expect(prefixed.displayTag == "v1.2.3")

        let prerelease = AvailableUpdate(displayVersion: "1.2.0-beta.1", buildVersion: "4", infoURL: nil, publishedAt: nil)
        #expect(prerelease.displayTag == "v1.2.0-beta.1")
    }

    @MainActor
    @Test func unconfiguredUpdaterDoesNotStartDriver() {
        var createdDrivers = 0
        let checker = UpdateChecker(
            currentVersionProvider: { "1.0.0" },
            currentBuildProvider: { "1" },
            configurationResult: .failure(.missingPublicEDKey),
            driverFactory: { callbacks in
                createdDrivers += 1
                return FakeSparkleUpdaterDriver(callbacks: callbacks)
            }
        )

        #expect(!checker.isConfigured)
        #expect(checker.status == .notConfigured)
        #expect(!checker.canCheckForUpdates)

        checker.start(automaticallyChecksForUpdates: true)
        checker.checkForUpdates()
        checker.setAutomaticChecksEnabled(false)

        #expect(createdDrivers == 0)
        #expect(checker.status == .notConfigured)
        #expect(!checker.canCheckForUpdates)
    }

    @MainActor
    @Test func configuredUpdaterStartsSyncsAutomaticChecksAndTriggersCheck() {
        let validConfig = SparkleConfiguration(
            feedURL: URL(string: "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml")!,
            publicEDKey: Data(repeating: 0x11, count: 32).base64EncodedString()
        )
        var capturedDriver: FakeSparkleUpdaterDriver?

        let checker = UpdateChecker(
            currentVersionProvider: { "1.0" },
            currentBuildProvider: { "5" },
            configurationResult: .success(validConfig),
            driverFactory: { callbacks in
                let driver = FakeSparkleUpdaterDriver(callbacks: callbacks)
                capturedDriver = driver
                return driver
            }
        )

        #expect(checker.isConfigured)
        #expect(checker.formattedCurrentVersion == "1.0.0")
        #expect(checker.status == .idle)
        #expect(!checker.canCheckForUpdates)

        checker.start(automaticallyChecksForUpdates: false)
        #expect(capturedDriver?.startCallCount == 1)
        #expect(capturedDriver?.automaticallyChecksForUpdates == false)
        #expect(checker.canCheckForUpdates)

        checker.setAutomaticChecksEnabled(true)
        #expect(capturedDriver?.automaticallyChecksForUpdates == true)

        checker.checkForUpdates()
        #expect(checker.status == .checking)
        #expect(checker.isChecking)
        #expect(capturedDriver?.checkForUpdatesCallCount == 1)
    }

    @MainActor
    @Test func gentleReminderFlowShowsBadgeAndClearsWhenSessionFinishes() {
        let validConfig = SparkleConfiguration(
            feedURL: URL(string: "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml")!,
            publicEDKey: Data(repeating: 0x11, count: 32).base64EncodedString()
        )
        let fixedNow = Date(timeIntervalSince1970: 1_750_000_000)
        var capturedDriver: FakeSparkleUpdaterDriver?

        let checker = UpdateChecker(
            currentVersionProvider: { "1.0.0" },
            currentBuildProvider: { "1" },
            configurationResult: .success(validConfig),
            driverFactory: { callbacks in
                let driver = FakeSparkleUpdaterDriver(callbacks: callbacks)
                capturedDriver = driver
                return driver
            },
            now: { fixedNow }
        )

        checker.start(automaticallyChecksForUpdates: true)
        let update = AvailableUpdate(displayVersion: "1.1.0", buildVersion: "10", infoURL: nil, publishedAt: fixedNow)

        capturedDriver?.callbacks.onFoundValidUpdate(update, fixedNow)
        #expect(checker.hasAvailableUpdate)
        #expect(checker.availableUpdate == update)
        #expect(checker.status == .updateAvailable(update, checkedAt: fixedNow))

        checker.checkForUpdates()
        #expect(capturedDriver?.checkForUpdatesCallCount == 1)
        #expect(checker.status == .updateAvailable(update, checkedAt: fixedNow))

        capturedDriver?.callbacks.onWillFinishUpdateSession()
        #expect(!checker.hasAvailableUpdate)
        #expect(checker.availableUpdate == nil)
        #expect(checker.status == .idle)
    }

    @MainActor
    @Test func upToDateAndErrorClassificationBehavior() {
        let validConfig = SparkleConfiguration(
            feedURL: URL(string: "https://github.com/thrxpt/Klip/releases/latest/download/appcast.xml")!,
            publicEDKey: Data(repeating: 0x11, count: 32).base64EncodedString()
        )
        let checkedDate = Date(timeIntervalSince1970: 1_760_000_000)
        var capturedDriver: FakeSparkleUpdaterDriver?

        let checker = UpdateChecker(
            currentVersionProvider: { "1.0" },
            currentBuildProvider: { "1" },
            configurationResult: .success(validConfig),
            driverFactory: { callbacks in
                let driver = FakeSparkleUpdaterDriver(callbacks: callbacks)
                capturedDriver = driver
                return driver
            },
            now: { checkedDate }
        )

        checker.start(automaticallyChecksForUpdates: true)
        capturedDriver?.callbacks.onDidNotFindUpdate(checkedDate)
        #expect(checker.lastCheckedAt == checkedDate)
        #expect(checker.status == .upToDate(current: "1.0.0", checkedAt: checkedDate))

        // Background error preserves the prior up-to-date status silently.
        capturedDriver?.callbacks.onDidFinishUpdateCycle(.background, .failed("Offline"))
        #expect(checker.status == .upToDate(current: "1.0.0", checkedAt: checkedDate))

        // User-initiated error surfaces the failure message.
        checker.checkForUpdates()
        #expect(checker.status == .checking)
        capturedDriver?.callbacks.onDidFinishUpdateCycle(.userInitiated, .failed("Timed out"))
        #expect(checker.status == .failed("Timed out"))

        // Sparkle no-update (1001) and installation-canceled (4007) do not surface as errors.
        #expect(UpdateCycleError.classify(domain: "SUSparkleErrorDomain", code: 1001, description: "No update") == .noUpdate)
        #expect(UpdateCycleError.classify(domain: "SUSparkleErrorDomain", code: 4007, description: "Canceled") == .canceled)
        #expect(UpdateCycleError.classify(domain: "SUSparkleErrorDomain", code: 2001, description: "Download failed") == .failed("Download failed"))

        checker.checkForUpdates()
        #expect(checker.status == .checking)
        capturedDriver?.callbacks.onDidFinishUpdateCycle(.userInitiated, .noUpdate)
        #expect(checker.status == .upToDate(current: "1.0.0", checkedAt: checkedDate))

        checker.checkForUpdates()
        #expect(checker.status == .checking)
        capturedDriver?.callbacks.onDidFinishUpdateCycle(.userInitiated, .canceled)
        #expect(checker.status == .upToDate(current: "1.0.0", checkedAt: checkedDate))
    }

    @Test func settingsDefaultsAndDecodesAutomaticUpdatesFlag() throws {
        let legacyJSON = "{\"schemaVersion\": 3, \"autoFixEnabled\": true}"
        let decodedLegacy = try JSONDecoder().decode(KlipSettings.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.automaticallyCheckForUpdates == true)

        var updated = KlipSettings.default
        updated.automaticallyCheckForUpdates = false
        let encoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(KlipSettings.self, from: encoded)
        #expect(roundTripped.automaticallyCheckForUpdates == false)
    }

    @MainActor
    @Test func menuBarBadgedIconRendersTemplateImageForValidSymbol() {
        let image = MenuBarIconRenderer.badgedImage(symbolName: "keyboard")
        #expect(image != nil)
        #expect(image?.isTemplate == true)
        #expect(image?.size == MenuBarIconRenderer.canvasSize)

        #expect(MenuBarIconRenderer.badgedImage(symbolName: "not.a.real.klip.symbol") == nil)
    }
}
