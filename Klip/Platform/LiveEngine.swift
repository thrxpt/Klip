import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

nonisolated struct AppIdentity: Sendable, Hashable {
    let pid: pid_t
    let bundleID: String?
    let name: String
}

nonisolated enum LiveEngineError: Error, LocalizedError {
    case accessibilityNotGranted
    case eventTapCreationFailed

    var errorDescription: String? {
        switch self {
        case .accessibilityNotGranted:
            return "Accessibility permission has not been granted."
        case .eventTapCreationFailed:
            return "macOS refused to create the keyboard event tap."
        }
    }
}

nonisolated protocol LiveEngineControlling: AnyObject, Sendable {
    var sideEffects: AsyncStream<SessionSideEffect> { get }
    var onObservedLayout: (@Sendable (LayoutID) -> Void)? { get set }

    func start() throws
    func stop()
    func update(settings: KlipSettings)
    func update(frontmost app: AppIdentity?)
    func update(activeLayout layout: LayoutID?)
    func notifyInputSourceSwitched()
    func seedPastedConversion(
        original: String,
        replacement: String,
        sourceLayout: LayoutID,
        targetLayout: LayoutID,
        pendingUnlearn: String?
    )
}

nonisolated extension LiveEngineControlling {
    func seedPastedConversion(
        original: String,
        replacement: String,
        sourceLayout: LayoutID,
        targetLayout: LayoutID
    ) {
        seedPastedConversion(
            original: original,
            replacement: replacement,
            sourceLayout: sourceLayout,
            targetLayout: targetLayout,
            pendingUnlearn: nil
        )
    }
}

/// Runs CGEventTap and TypingSession strictly confined to one dedicated `klip.tap` RunLoop thread.
nonisolated final class LiveEngine: LiveEngineControlling, @unchecked Sendable {
    private struct HeldKey {
        let keyCode: UInt16
        let isKeyDown: Bool
        let flags: CGEventFlags
    }

    let sideEffects: AsyncStream<SessionSideEffect>
    var onObservedLayout: (@Sendable (LayoutID) -> Void)?
    private let continuation: AsyncStream<SessionSideEffect>.Continuation

    private var thread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var tapPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var holdTimer: CFRunLoopTimer?

    // Accessed exclusively on `tapRunLoop`.
    private var session: TypingSession
    private var frontmost: AppIdentity?
    private var pushedLayout: LayoutID?
    private var isHoldingForLayoutSwitch = false
    private var heldKeys: [HeldKey] = []
    private let keyboard = SyntheticKeyboard()

    init(
        settings: KlipSettings,
        lexicon: any Lexicon,
        segmenter: any WordSegmenter,
        frontmost: AppIdentity?,
        activeLayout: LayoutID?
    ) {
        let detector = LayoutDetector(lexicon: lexicon, segmenter: segmenter)
        let typoCorrector = TypoCorrector(
            lexicon: lexicon,
            segmenter: segmenter,
            suggester: SystemTypoSuggester()
        )
        self.session = TypingSession(
            detector: detector,
            typoCorrector: typoCorrector,
            settings: settings
        )
        self.frontmost = frontmost
        self.pushedLayout = activeLayout

        var capturedContinuation: AsyncStream<SessionSideEffect>.Continuation!
        self.sideEffects = AsyncStream { continuation in
            capturedContinuation = continuation
        }
        self.continuation = capturedContinuation
    }

    func start() throws {
        guard PermissionMonitor.checkAccessibilityTrusted(prompt: false) else {
            throw LiveEngineError.accessibilityNotGranted
        }

        let ready = DispatchSemaphore(value: 0)
        var startupError: Error?

        let worker = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }
            let loop = CFRunLoopGetCurrent()
            self.tapRunLoop = loop

            let mask: CGEventMask =
                (1 << CGEventType.keyDown.rawValue) |
                (1 << CGEventType.keyUp.rawValue) |
                (1 << CGEventType.leftMouseDown.rawValue) |
                (1 << CGEventType.rightMouseDown.rawValue) |
                (1 << CGEventType.otherMouseDown.rawValue)

            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: klipTapCallback,
                userInfo: userInfo
            ) else {
                startupError = LiveEngineError.eventTapCreationFailed
                ready.signal()
                return
            }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            self.tapPort = port
            self.runLoopSource = source
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()

            CFRunLoopRun()
        }

        worker.name = "klip.tap"
        worker.qualityOfService = .userInteractive
        self.thread = worker
        worker.start()

        ready.wait()
        if let startupError {
            throw startupError
        }
    }

    func stop() {
        guard let loop = tapRunLoop else {
            continuation.finish()
            return
        }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) {
            self.cancelHoldTimer()
            self.heldKeys.removeAll()
            if let port = self.tapPort {
                CGEvent.tapEnable(tap: port, enable: false)
                CFMachPortInvalidate(port)
            }
            if let source = self.runLoopSource {
                CFRunLoopRemoveSource(loop, source, .commonModes)
            }
            self.tapPort = nil
            self.runLoopSource = nil
            CFRunLoopStop(loop)
        }
        CFRunLoopWakeUp(loop)
        continuation.finish()
    }

    func update(settings: KlipSettings) {
        performOnTapLoop { engine in
            engine.session.settings = settings
        }
    }

    func update(frontmost app: AppIdentity?) {
        performOnTapLoop { engine in
            engine.frontmost = app
            _ = engine.session.handle(.caretMoved, in: engine.makeContext(produced: nil))
        }
    }

    func update(activeLayout layout: LayoutID?) {
        performOnTapLoop { engine in
            engine.pushedLayout = layout
        }
    }

    func notifyInputSourceSwitched() {
        performOnTapLoop { engine in
            engine.releaseHeldKeys()
        }
    }

    func seedPastedConversion(
        original: String,
        replacement: String,
        sourceLayout: LayoutID,
        targetLayout: LayoutID,
        pendingUnlearn: String? = nil
    ) {
        performOnTapLoop { engine in
            engine.session.seedPastedConversion(
                original: original,
                replacement: replacement,
                sourceLayout: sourceLayout,
                targetLayout: targetLayout,
                pendingUnlearn: pendingUnlearn
            )
        }
    }

    private func performOnTapLoop(_ block: @escaping (LiveEngine) -> Void) {
        guard let loop = tapRunLoop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self else { return }
            block(self)
        }
        CFRunLoopWakeUp(loop)
    }

    fileprivate func handleTapEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = tapPort {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            _ = session.handle(.caretMoved, in: makeContext(produced: nil))
            return Unmanaged.passUnretained(event)
        }

        if let tag = KlipEventTag.from(event), tag == .synthetic {
            return Unmanaged.passUnretained(event)
        }

        if isHoldingForLayoutSwitch, type == .keyDown || type == .keyUp {
            let kc = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if heldKeys.count < 16 {
                heldKeys.append(HeldKey(keyCode: kc, isKeyDown: type == .keyDown, flags: event.flags))
                return nil
            }
        }

        guard type != .keyUp else {
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            _ = session.handle(.caretMoved, in: makeContext(produced: nil))
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        let targetPID = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
        if targetPID != 0, let frontmost, targetPID != frontmost.pid {
            _ = session.handle(.caretMoved, in: makeContext(produced: nil))
            return Unmanaged.passUnretained(event)
        }

        let decoded = decodeKeyDown(event)
        if decoded.swallowAutorepeat {
            return nil
        }
        let context = makeContext(produced: decoded.produced)
        let response = session.handle(decoded.input, in: context)

        if !response.output.isEmpty {
            keyboard.post(response.output, via: .tapProxy(proxy))
        }

        var didRequestSwitch = false
        for effect in response.sideEffects {
            if case .selectInputSource(let layout) = effect {
                pushedLayout = layout
                didRequestSwitch = true
            }
            continuation.yield(effect)
        }

        if didRequestSwitch {
            beginHoldForLayoutSwitch()
        } else if let produced = decoded.produced,
                  let observed = inferredLayout(from: produced),
                  observed != pushedLayout {
            pushedLayout = observed
            onObservedLayout?(observed)
        }

        return response.disposition == .pass ? Unmanaged.passUnretained(event) : nil
    }

    private func decodeKeyDown(_ event: CGEvent) -> (input: SessionInput, produced: Unicode.Scalar?, swallowAutorepeat: Bool) {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let modifiers = extractModifiers(flags)
        let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        let hotkey = session.settings.convertHotkey
        if keyCode == hotkey.keyCode && modifiers == hotkey.modifiers {
            return (.hotkey, nil, isAutorepeat)
        }

        if modifiers.contains(.command) || modifiers.contains(.control) || modifiers.contains(.option) {
            return (.caretMoved, nil, false)
        }

        if keyCode == 0x33 {
            return (.backspace, nil, false)
        }
        if keyCode == Delimiter.space.keyCode {
            return (.delimiter(.space), nil, false)
        }
        if keyCode == Delimiter.returnKey.keyCode || keyCode == 0x4C {
            return (.delimiter(.returnKey), nil, false)
        }
        if keyCode == Delimiter.tab.keyCode {
            return (.delimiter(.tab), nil, false)
        }

        if Self.navigationOrSpecialKeyCodes.contains(keyCode) {
            return (.caretMoved, nil, false)
        }

        guard let position = KeyPosition(rawValue: keyCode) else {
            return (.caretMoved, nil, false)
        }

        let scalar = extractProducedScalar(from: event)
        let stroke = KeyStroke(
            position,
            shift: flags.contains(.maskShift),
            capsLock: flags.contains(.maskAlphaShift)
        )
        return (.key(TypedKey(stroke: stroke, produced: scalar)), scalar, false)
    }

    private func inferredLayout(from scalar: Unicode.Scalar) -> LayoutID? {
        if ScriptProfile.isThai(scalar) {
            return session.settings.layoutPair.thai
        }
        if ScriptProfile.isLatinLetter(scalar) {
            return session.settings.layoutPair.latin
        }
        return nil
    }

    private func makeContext(produced: Unicode.Scalar?) -> InputContext {
        let secure = IsSecureEventInputEnabled()
        let automation = session.settings.automation(for: frontmost?.bundleID)
        let inferredLayout = produced.flatMap { inferredLayout(from: $0) } ?? pushedLayout

        return InputContext(
            automation: automation,
            secureInput: secure,
            activeLayout: inferredLayout
        )
    }

    private func beginHoldForLayoutSwitch() {
        isHoldingForLayoutSwitch = true
        cancelHoldTimer()
        guard let loop = tapRunLoop else { return }
        let timer = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault,
            CFAbsoluteTimeGetCurrent() + 0.08,
            0,
            0,
            0
        ) { [weak self] _ in
            self?.releaseHeldKeys()
        }
        holdTimer = timer
        if let timer {
            CFRunLoopAddTimer(loop, timer, .commonModes)
        }
    }

    private func cancelHoldTimer() {
        if let timer = holdTimer {
            CFRunLoopTimerInvalidate(timer)
            holdTimer = nil
        }
    }

    private func releaseHeldKeys() {
        cancelHoldTimer()
        guard isHoldingForLayoutSwitch else { return }
        isHoldingForLayoutSwitch = false

        let pending = heldKeys
        heldKeys.removeAll()
        for item in pending {
            // Re-synthesize fresh key events with nil unicode cache so macOS translates them using the new layout.
            if let fresh = CGEvent(keyboardEventSource: nil, virtualKey: item.keyCode, keyDown: item.isKeyDown) {
                fresh.flags = item.flags
                fresh.post(tap: .cgSessionEventTap)
            }
        }
    }

    private func extractModifiers(_ flags: CGEventFlags) -> ModifierSet {
        var set: ModifierSet = []
        if flags.contains(.maskCommand) { set.insert(.command) }
        if flags.contains(.maskAlternate) { set.insert(.option) }
        if flags.contains(.maskControl) { set.insert(.control) }
        if flags.contains(.maskShift) { set.insert(.shift) }
        return set
    }

    private func extractProducedScalar(from event: CGEvent) -> Unicode.Scalar? {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
        guard length == 1 else { return nil }
        return Unicode.Scalar(chars[0])
    }

    private static let navigationOrSpecialKeyCodes: Set<UInt16> = [
        53, 71, 114, 115, 116, 117, 119, 121,
        123, 124, 125, 126,
        96, 97, 98, 99, 100, 101, 103, 105, 107, 109, 111, 113, 118, 120, 122,
    ]
}

nonisolated private func klipTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else {
        return Unmanaged.passUnretained(event)
    }
    let engine = Unmanaged<LiveEngine>.fromOpaque(refcon).takeUnretainedValue()
    return engine.handleTapEvent(proxy: proxy, type: type, event: event)
}
