import AppKit
import Carbon.HIToolbox
import CoreGraphics

@MainActor
final class LocalInputLock {
    private static let basicEvents: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged,
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp, .mouseMoved, .scrollWheel,
        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged
    ]
    private static let gestureEvents: [NSEvent.EventType] = [
        .systemDefined, .gesture, .magnify, .swipe, .rotate,
        .beginGesture, .endGesture, .smartMagnify, .pressure, .directTouch
    ]
    private static let basicMask = basicEvents.reduce(CGEventMask(0)) {
        $0 | (1 << $1.rawValue)
    }
    private static let tabletMask = CGEventMask(1 << CGEventType.tabletPointer.rawValue)
        | CGEventMask(1 << CGEventType.tabletProximity.rawValue)
    private static let inputMask = gestureEvents.reduce(basicMask | tabletMask) {
        $0 | (1 << $1.rawValue)
    }

    struct InputPolicy {
        let allowOtherSoftware: Bool
        var codexPIDs: Set<Int64> = []

        func allows(_ sourcePID: Int64) -> Bool {
            sourcePID > 0 && (allowOtherSoftware || codexPIDs.contains(sourcePID))
        }
    }

    enum Decision: Equatable {
        case pass
        case block
        case update(UnlockCode.Feedback)
    }

    struct TrialChecks {
        var keyboard = false
        var click = false
        var scroll = false
        var interrupted = false

        mutating func recordBlocked(_ type: CGEventType) {
            switch type {
            case .keyDown: keyboard = true
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: click = true
            case .scrollWheel: scroll = true
            default: break
            }
        }

        @MainActor var summary: String {
            let observed = [keyboard ? tr("trial.keys") : nil, click ? tr("trial.clicks") : nil, scroll ? tr("trial.scroll") : nil].compactMap { $0 }
            if observed.isEmpty { return tr("trial.none") }
            return tr("trial.blocked", observed.joined(separator: Localization.shared.listSeparator))
        }
    }

    private var policy: InputPolicy
    private(set) var trialChecks: TrialChecks?
    private var applications: NSKeyValueObservation?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var unlockCode: UnlockCode
    private var verification: Task<Void, Never>?
    private var pendingRelease: (key: Int64, deadline: TimeInterval)?
    private var lastCoverageCheck: TimeInterval = 0
    private let dimAfter: TimeInterval?
    private var lastInteraction: TimeInterval
    private(set) var dimmed = false
    private let onFeedback: (UnlockCode.Feedback) -> Void

    init(credential: UnlockCredential, policy: InputPolicy, dimAfter: TimeInterval? = nil,
         now: TimeInterval = ProcessInfo.processInfo.systemUptime,
         onFeedback: @escaping (UnlockCode.Feedback) -> Void) {
        self.dimAfter = dimAfter
        lastInteraction = now
        self.policy = policy
        if credential.isTrial { trialChecks = TrialChecks() }
        unlockCode = UnlockCode(credential: credential)
        self.onFeedback = onFeedback
    }

    isolated deinit {
        stop()
    }

    private func refreshCodexProcesses() {
        let apps = NSWorkspace.shared.runningApplications
        policy.codexPIDs = Set(apps.compactMap { app in
            guard app.bundleIdentifier == "com.openai.sky.CUAService" ||
                    app.bundleIdentifier == "com.openai.codex" else { return nil }
            return Int64(app.processIdentifier)
        })
    }

    func start() -> Bool {
        if !policy.allowOtherSoftware {
            applications = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.applications != nil else { return }
                    self.refreshCodexProcesses()
                }
            }
            refreshCodexProcesses()
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: Self.inputMask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let lock = Unmanaged<LocalInputLock>.fromOpaque(context).takeUnretainedValue()
                // The only run-loop source for this tap is installed on the main loop below.
                let pass = MainActor.assumeIsolated { lock.shouldPass(type, event) }
                return pass ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        CGEvent.tapEnable(tap: port, enable: false)
        guard let runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }

        tap = port
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)

        // macOS can create a tap with fewer events than requested.
        guard Self.confirmBasicInputCoverage(Self.readCoverage) else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        cancelVerification()
        pendingRelease = nil
        unlockCode.cancelEntry()
        applications = nil
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        tap = nil
    }

    func ensureActive() -> Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        if !CGEvent.tapIsEnabled(tap: tap) {
            interruptEntry()
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        guard CGEvent.tapIsEnabled(tap: tap) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastCoverageCheck >= 2 {
            guard Self.confirmBasicInputCoverage(Self.readCoverage) else { return false }
            lastCoverageCheck = now
        }
        return true
    }

    func feedback(secureInput: Bool) -> UnlockCode.Feedback {
        if secureInput { interruptEntry() }
        let now = ProcessInfo.processInfo.systemUptime
        if verification != nil { return .verifying }
        if let pendingRelease, now < pendingRelease.deadline { return .releasing }
        pendingRelease = nil
        return unlockCode.feedback(now: now)
    }

    // Only local input resets this clock. Session idle time also includes
    // automation, which may run continuously while the user is away.
    func updateDimming(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let dimAfter, !dimmed, now - lastInteraction >= dimAfter,
              pendingRelease == nil, verification == nil else { return }
        unlockCode.cancelEntry()
        dimmed = true
    }

    func resetDimming(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lastInteraction = now
        dimmed = false
    }

    private func cancelVerification() {
        verification?.cancel()
        verification = nil
    }

    func interruptEntry() {
        cancelVerification()
        pendingRelease = nil
        trialChecks?.interrupted = true
        unlockCode.cancelEntry()
    }

    // Derive the key off the tap's run loop, only after the matching physical
    // Return key-up. A stopped or interrupted lock must ignore late results.
    private func verify(_ candidate: Data, with verifier: PasswordVerifier) {
        verification = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let matches = await Task.detached(priority: .userInitiated) { verifier.matches(candidate) }.value
            guard let self, !Task.isCancelled else { return }
            self.verification = nil
            if let tap = self.tap, IsSecureEventInputEnabled() || !CGEvent.tapIsEnabled(tap: tap) {
                self.interruptEntry()
                return
            }
            let result = matches ? UnlockCode.Feedback.unlocked :
                self.unlockCode.rejected(now: ProcessInfo.processInfo.systemUptime)
            self.onFeedback(result)
        }
    }

    private func shouldPass(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch filter(type, event, secureInput: IsSecureEventInputEnabled()) {
        case .pass:
            return true
        case .block:
            return false
        case .update(let feedback):
            DispatchQueue.main.async { [weak self] in
                guard let self, self.tap != nil else { return }
                self.onFeedback(feedback)
            }
            return false
        }
    }

    func filter(_ type: CGEventType, _ event: CGEvent, secureInput: @autoclosure () -> Bool,
                now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Decision {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            interruptEntry()
            lastCoverageCheck = 0
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return .pass
        }

        let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
        if policy.allows(sourcePID) { return .pass }
        guard sourcePID == 0 else { return .block }
        trialChecks?.recordBlocked(type)
        if dimAfter != nil {
            let press = type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0
            let click = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
            if press || click || type == .flagsChanged {
                let waking = dimmed
                resetDimming(now: now)
                // Consume the entire first press, including Return. Repeats and
                // the release cannot arm password entry or reach the desktop.
                if waking { return .update(.idle) }
            }
            if dimmed { return .block }
        }
        guard type == .keyDown || type == .keyUp else { return .block }
        guard !secureInput() else {
            interruptEntry()
            return .block
        }
        guard verification == nil else { return .block }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp {
            guard let pending = pendingRelease, pending.key == key else { return .block }
            defer {
                pendingRelease = nil
                unlockCode.cancelEntry()
            }
            guard now < pending.deadline else { return .block }
            switch unlockCode.credential {
            case .trial:
                return .update(.unlocked)
            case .saved(let verifier):
                guard let candidate = unlockCode.submitted else { return .block }
                verify(candidate, with: verifier)
                return .update(.verifying)
            }
        }
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return .block }
        // A missed key-up must not leave an unlock waiting for some later key release.
        if pendingRelease != nil { unlockCode.cancelEntry() }
        pendingRelease = nil
        guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty,
              let feedback = unlockCode.keyDown(key, flags: event.flags, now: now)
        else { return .block }
        if feedback == .unlocked || feedback == .releasing {
            pendingRelease = (key, now + 15)
            return .update(.releasing)
        }
        return .update(feedback)
    }

    // A transient enumeration error is different from confirmed loss of keyboard coverage.
    static func confirmBasicInputCoverage(_ query: () -> Bool?) -> Bool {
        query() ?? query() ?? false
    }

    private static func readCoverage() -> Bool? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return nil }
        // Leave room for taps created between the count and the list calls.
        let capacity = count + 16
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(capacity))
        guard CGGetEventTapList(capacity, &taps, &count) == .success, count > 0, count < capacity else { return nil }
        return taps.prefix(Int(count)).contains(where: coversBasicInput)
    }

    static func coversBasicInput(_ info: CGEventTapInformation) -> Bool {
        info.tappingProcess == getpid() && info.enabled && info.tapPoint == .cgSessionEventTap &&
            info.processBeingTapped == 0 && info.options == .defaultTap &&
            (info.eventsOfInterest & basicMask) == basicMask
    }
}
