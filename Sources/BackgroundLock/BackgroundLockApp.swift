import SwiftUI
// The macOS SDK imports the read-only AX prompt key as a mutable C global.
@preconcurrency import ApplicationServices
import Carbon.HIToolbox

@main
@MainActor
enum BackgroundLockApp {
    static func main() {
        let application = NSApplication.shared
        // Older builds share this bundle ID, the password and the same daily records.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
            let alert = NSAlert()
            alert.messageText = tr("app.duplicate")
            alert.informativeText = tr("app.quitPrior")
            alert.runModal()
            return
        }
        let delegate = AppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let controls = ControlState()
    private let artwork = Artwork()
    private var eye: EyeMonitor { controls.eye }
    private var window: NSWindow?
    private var lock: LocalInputLock?
    private var rescue: RescueSwitch?
    private var curtains: [LockCurtain] = []
    private var sleepActivity: NSObjectProtocol?
    private var wakeTimer: Timer?
    private var healthTimer: Timer?
    private var trialDeadline: TimeInterval?
    private var lastTrial: (reason: String, checks: LocalInputLock.TrialChecks)?
    private var idleTimer: Timer?
    private var idlePassword: Data?
    private var black: Bool {
        get { UserDefaults.standard.bool(forKey: "blackClock") }
        set { UserDefaults.standard.set(newValue, forKey: "blackClock") }
    }
    private var allowOtherSoftware = false
    private var allowRescue: Bool {
        get { UserDefaults.standard.bool(forKey: "allowRescue") }
        set { UserDefaults.standard.set(newValue, forKey: "allowRescue") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["allowRescue": true])
        eye.attach(artwork: artwork) { [weak self] in
            guard let self, self.lock == nil else { return }
            self.updateMenu()
        }
        updateMenu()
        showControlPanel()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(suspendInput), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(scheduleIdleTimer), name: name, object: nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showControlPanel()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if lock == nil {
            refreshPermissions()
            eye.checkNotificationPermission()
        }
    }

    private func refreshPermissions() {
        controls.accessibility = AXIsProcessTrusted()
        controls.monitoring = CGPreflightListenEventAccess()
    }

    @objc private func showControlPanel() {
        guard lock == nil, NSApp.modalWindow == nil else { return }
        if window == nil {
            let panel = ControlPanel(state: controls, artwork: artwork) { [weak self] action in
                // Finish SwiftUI's event before entering a modal AppKit run loop.
                DispatchQueue.main.async { self?.performControlAction(action) }
            }
            window = panel.makeWindow()
            window?.center()
        }
        refreshPermissions()
        NSApp.activate()
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func performControlAction(_ action: ControlAction) {
        guard lock == nil, NSApp.modalWindow == nil else { return }
        switch action {
        case .language(let choice):
            Localization.shared.select(choice)
            window?.title = tr("app.title")
            updateMenu()
        case .wake(let choice): setWake(choice)
        case .cover: lockDesktop()
        case .trial: tryCurtain()
        case .password: changePassword()
        case .permissions: requestPermissions()
        case .idle: toggleIdle()
        case .compatibility: toggleCompatibility()
        case .rescue: toggleRescue()
        case .background:
            black.toggle()
            controls.black = black
        case .quit: quit()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        wakeTimer?.invalidate()
        if let sleepActivity { ProcessInfo.processInfo.endActivity(sleepActivity) }
        eye.shutdown()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        lock == nil ? .terminateNow : .terminateCancel
    }

    private func updateMenu() {
        let isLocked = lock != nil
        let title = isLocked ? tr("app.covered") : tr("app.title")
        if !isLocked, let icon = NSImage(named: "AppIcon")?.copy() as? NSImage {
            icon.size = NSSize(width: 20, height: 20)
            icon.accessibilityDescription = title
            statusItem.button?.image = icon
        } else {
            statusItem.button?.image = NSImage(
                systemSymbolName: isLocked ? "lock.fill" : "lock.open",
                accessibilityDescription: title
            )
        }
        statusItem.button?.toolTip = title
        updateEyeStatus(hidden: isLocked)

        let menu = NSMenu()
        if isLocked {
            menu.addItem(withTitle: tr("unlock.menu"), action: nil, keyEquivalent: "")
        } else {
            controls.black = black
            controls.idle = idlePassword != nil
            controls.compatibility = allowOtherSoftware
            controls.rescue = allowRescue
            if let lastTrial {
                controls.trialResult = tr("trial.last", tr(lastTrial.reason)) + "\n" + lastTrial.checks.summary
                    + (lastTrial.checks.interrupted ? "\n" + tr("trial.interrupted") : "")
            }
            addItem(tr("app.open"), action: #selector(openCoverControls), to: menu)
            addItem(tr("eye.menu"), action: #selector(openEyes), to: menu)
            if eye.rules.enabled {
                let session = eye.engine.currentBreak
                if session == nil {
                    if eye.rules.mode == .smart && !eye.working && eye.engine.clock.pauseUntil == nil &&
                        eye.engine.clock.snoozedUntil == nil {
                        menu.addItem(withTitle: tr("focus.whileIdle"), action: nil, keyEquivalent: "")
                    } else if let due = eye.engine.nextReminder(eye.rules) {
                        let label = eye.engine.clock.pauseUntil == nil ? "focus.nextAt" : "eye.until"
                        let time = MoonlightClock.digits(for: eye.engine.clock.pauseUntil ?? due)
                        menu.addItem(withTitle: tr(label, time), action: nil, keyEquivalent: "")
                    }
                    addItem(tr("eye.restMenu", eye.rules.duration), action: #selector(startRest), to: menu)
                    let paused = eye.engine.clock.pauseUntil != nil
                    let item = addItem(paused ? tr("eye.resumeMenu") : tr("eye.pauseMenu"), action: #selector(togglePause), to: menu)
                    item.isEnabled = eye.rules.reminders
                } else if eye.rules.skip == .button {
                    if eye.engine.canSnooze(eye.rules) {
                        addItem(tr("focus.later"), action: #selector(delayRest), to: menu)
                    }
                    addItem(tr("eye.skipMenu"), action: #selector(skipRest), to: menu)
                }
            }
            menu.addItem(.separator())
            addItem(tr("cover.start"), action: #selector(lockDesktop), to: menu)
            addItem(tr("trial.menu"), action: #selector(tryCurtain), to: menu)
            if let lastTrial {
                menu.addItem(withTitle: tr("trial.last", tr(lastTrial.reason)), action: nil, keyEquivalent: "")
                menu.addItem(withTitle: lastTrial.checks.summary, action: nil, keyEquivalent: "")
                if lastTrial.checks.interrupted {
                    menu.addItem(withTitle: tr("trial.interrupted"), action: nil, keyEquivalent: "")
                }
            }
            menu.addItem(.separator())
            let wakeMenu = NSMenu()
            for choice in WakeChoice.allCases {
                let item = addItem(choice.label, action: #selector(chooseWake(_:)), to: wakeMenu)
                item.tag = choice.rawValue
                item.state = controls.wake == choice ? .on : .off
            }
            let wakeItem = menu.addItem(withTitle: tr("wake.title"), action: nil, keyEquivalent: "")
            wakeItem.submenu = wakeMenu
            addItem(tr("cover.idleMenu"), action: #selector(toggleIdle), to: menu)
                .state = idlePassword == nil ? .off : .on
            addItem(tr("cover.softwareMenu"), action: #selector(toggleCompatibility), to: menu)
                .state = allowOtherSoftware ? .on : .off
            addItem(tr("cover.rescueMenu"), action: #selector(toggleRescue), to: menu)
                .state = allowRescue ? .on : .off
            menu.addItem(.separator())
            addItem(tr("pin.menu"), action: #selector(changePassword), to: menu)
            addItem(tr("permissions.menu"), action: #selector(requestPermissions), to: menu)
            menu.addItem(.separator())
            addItem(tr("app.quit"), action: #selector(quit), to: menu)
        }
        statusItem.menu = menu
    }

    @objc private func openCoverControls() { controls.eye.page = .cover; showControlPanel() }
    @objc private func openEyes() { eye.page = .today; showControlPanel() }
    @objc private func startRest() { eye.restNow() }
    @objc private func delayRest() { eye.snooze() }
    @objc private func skipRest() { eye.skip() }
    @objc private func togglePause() { eye.pause(minutes: eye.engine.clock.pauseUntil == nil ? 30 : nil) }

    private func updateEyeStatus(hidden: Bool) {
        let rules = eye.rules
        let engine = eye.engine
        var parts: [String] = []
        let visible = rules.enabled && !hidden
        if visible {
            if rules.barFatigue { parts.append("\(engine.percent)%") }
            if rules.barNext == true {
                if let session = engine.currentBreak {
                    parts.append("☕︎ " + MoonlightClock.digits(for: session.end))
                } else if let until = engine.clock.pauseUntil {
                    parts.append("Ⅱ " + MoonlightClock.digits(for: until))
                } else if let due = engine.nextReminder(rules) {
                    let active = rules.mode == .continuous || eye.working || engine.clock.snoozedUntil != nil
                    parts.append(active ? "◷ " + MoonlightClock.digits(for: due) : "◷ —")
                }
            }
            if rules.barUsage { parts.append(EyeTime.short(engine.day.usage)) }
            if rules.barCount { parts.append(tr("eye.count", engine.day.reminders)) }
            statusItem.button?.toolTip = tr("eye.status", engine.percent, EyeTime.short(engine.day.usage))
        }
        let label = parts.joined(separator: " · ")
        let color: NSColor
        if engine.day.usage >= rules.secondHours * 3600 { color = .systemRed }
        else if engine.day.usage >= rules.firstHours * 3600 { color = .systemOrange }
        else { color = .labelColor }
        statusItem.length = label.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        statusItem.button?.imagePosition = label.isEmpty ? .imageOnly : .imageLeading
        statusItem.button?.attributedTitle = NSAttributedString(string: label, attributes: [
            .foregroundColor: color, .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        ])
        NSApp.dockTile.badgeLabel = visible && rules.dock ? "\(engine.percent)%" : nil
    }

    @discardableResult
    private func addItem(_ title: String, action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggleRescue() {
        allowRescue.toggle()
        updateMenu()
    }

    @objc private func toggleCompatibility() {
        allowOtherSoftware.toggle()
        updateMenu()
    }

    @objc private func toggleIdle() {
        if idlePassword == nil {
            guard let password = configuredPassword(for: tr("pin.enable")) else { return }
            idlePassword = password
            scheduleIdleTimer()
        } else {
            idlePassword = nil
            pauseIdleTimer()
        }
        updateMenu()
    }

    @objc private func suspendInput() {
        // Uptime pauses during sleep. A pending password or key release must not survive it.
        lock?.interruptEntry()
        pauseIdleTimer()
    }

    private func pauseIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil
    }

    @objc private func scheduleIdleTimer() {
        checkAfterIdleDelay(Self.idleInterval)
    }

    private nonisolated static let idleInterval: TimeInterval = 300

    private func checkAfterIdleDelay(_ delay: TimeInterval) {
        pauseIdleTimer()
        guard idlePassword != nil, lock == nil else { return }
        idleTimer = Timer.scheduledTimer(timeInterval: delay, target: self,
                                         selector: #selector(checkIdle), userInfo: nil, repeats: false)
    }

    nonisolated static func nextIdleCheck(idle: TimeInterval, ready: Bool) -> TimeInterval? {
        guard idle.isFinite, idle >= 0 else { return 10 }
        if idle < idleInterval { return max(1, idleInterval - idle) }
        return ready ? nil : 10
    }

    @objc private func checkIdle() {
        guard lock == nil, let password = idlePassword else { return }
        // kCGAnyInputEventType is a C macro that Swift does not import.
        guard let anyInput = CGEventType(rawValue: .max) else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
        let ready = !eye.isAway && !IsSecureEventInputEnabled() && !NSScreen.screens.isEmpty && NSApp.modalWindow == nil
        if let delay = Self.nextIdleCheck(idle: idle, ready: ready) {
            checkAfterIdleDelay(delay)
            return
        }
        beginCover(password: password, trial: false)
    }

    private func configuredPassword(for button: String) -> Data? {
        do {
            return try PasswordStore.load() ?? setPassword(button: button)
        } catch {
            showAlert(tr("error.readPin"), details: error.localizedDescription)
            return nil
        }
    }

    @objc private func lockDesktop() {
        guard lock == nil, let password = configuredPassword(for: tr("pin.cover")) else { return }
        beginCover(password: password, trial: false)
    }

    @objc private func tryCurtain() {
        guard lock == nil else { return }
        let trialCode = String(Int.random(in: 100000...999999))
        guard let code = showSetupDialog(.trial(trialCode)) else { return }
        beginCover(password: code, trial: true)
    }

    private func beginCover(password: Data, trial: Bool) {
        guard lock == nil, !eye.isAway else { return }
        guard !NSScreen.screens.isEmpty, !IsSecureEventInputEnabled() else {
            showAlert(tr("error.cover"), details: tr("error.display"))
            return
        }
        let policy = LocalInputLock.InputPolicy(allowOtherSoftware: allowOtherSoftware)
        let input = LocalInputLock(password: password, policy: policy, trial: trial) { [weak self] feedback in
            if feedback == .unlocked {
                self?.finishLock(reason: "trial.unlocked")
            } else {
                self?.refreshCurtains()
            }
        }
        pauseIdleTimer()
        guard input.start() else {
            idlePassword = nil
            updateMenu()
            showAlert(tr("error.input"), details: tr("error.permissions"))
            return
        }
        lock = input
        eye.setAway(.cover, true)
        // Keep the controls out of the automation target's way. Do not reactivate on unlock.
        window?.orderOut(nil)
        if NSApp.isActive { NSApp.deactivate() }
        trialDeadline = trial ? ProcessInfo.processInfo.systemUptime + 30 : nil
        if allowRescue || trial {
            rescue = RescueSwitch(allowChord: allowRescue, trialDeadline: trialDeadline)
        }
        reconcileSleep()
        screensChanged()
        updateMenu()
        let timer = Timer(timeInterval: 0.5, target: self, selector: #selector(checkTap), userInfo: nil, repeats: true)
        healthTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func screensChanged() {
        guard lock != nil else { eye.presentBreak(); return }
        let previous = curtains
        curtains = NSScreen.screens.map { LockCurtain(frame: $0.frame, artwork: artwork, black: black) }
        refreshCurtains()
        curtains.forEach { $0.show() }
        previous.forEach { $0.close() }
    }

    @objc private func checkTap() {
        guard let lock else { return }
        if let trialDeadline, ProcessInfo.processInfo.systemUptime >= trialDeadline {
            finishLock(reason: "trial.expired")
            return
        }
        guard lock.ensureActive() else {
            idlePassword = nil
            finishLock(reason: "trial.failed")
            showAlert(tr("error.stopped"), details: tr("error.recheck"))
            return
        }
        refreshCurtains()
    }

    private func refreshCurtains() {
        guard let lock else { return }
        let secure = IsSecureEventInputEnabled()
        let feedback = lock.feedback(secureInput: secure)
        let seconds = trialDeadline.map { max(0, Int(ceil($0 - ProcessInfo.processInfo.systemUptime))) }
        for curtain in curtains {
            curtain.refresh(feedback: feedback, secureInput: secure, trialSeconds: seconds)
        }
    }

    private func finishLock(reason: String) {
        if let checks = lock?.trialChecks { lastTrial = (reason, checks) }
        healthTimer?.invalidate()
        healthTimer = nil
        curtains.forEach { $0.close() }
        curtains.removeAll()
        lock?.stop()
        lock = nil
        rescue?.stop()
        rescue = nil
        trialDeadline = nil
        reconcileSleep()
        eye.setAway(.cover, false)
        updateMenu()
        scheduleIdleTimer()
    }

    @objc private func chooseWake(_ sender: NSMenuItem) {
        if let choice = WakeChoice(rawValue: sender.tag) { setWake(choice) }
    }

    private func setWake(_ choice: WakeChoice) {
        wakeTimer?.invalidate()
        wakeTimer = nil
        controls.wake = choice
        controls.wakeUntil = choice.deadline(from: Date())
        if let end = controls.wakeUntil {
            let timer = Timer(fireAt: end, interval: 0, target: self, selector: #selector(expireWake),
                              userInfo: nil, repeats: false)
            RunLoop.main.add(timer, forMode: .common)
            wakeTimer = timer
        }
        reconcileSleep()
        updateMenu()
    }

    @objc private func expireWake() { setWake(.cover) }

    private func reconcileSleep() {
        // An independent timer must neither dismiss the cover nor cancel its assertion.
        let needed = controls.wake.keepsAwake(covered: lock != nil)
        if needed && sleepActivity == nil {
            sleepActivity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled], reason: tr("app.activity")
            )
        } else if !needed, let sleepActivity {
            ProcessInfo.processInfo.endActivity(sleepActivity)
            self.sleepActivity = nil
        }
    }

    @objc private func changePassword() {
        do {
            if let password = try setPassword(button: tr("pin.save")), idlePassword != nil {
                idlePassword = password
                scheduleIdleTimer()
            }
        } catch {
            showAlert(tr("error.savePin"), details: error.localizedDescription)
        }
    }

    private func setPassword(button: String) throws -> Data? {
        guard let password = showSetupDialog(.password(button)) else { return nil }
        try PasswordStore.save(password)
        return password
    }

    private func showSetupDialog(_ purpose: SetupDialog.Purpose) -> Data? {
        guard lock == nil, NSApp.modalWindow == nil else { return nil }
        var result: Data?
        let panel = SetupDialog(purpose: purpose) { value in
            result = value
            NSApp.stopModal()
        }.makePanel()
        panel.center()
        NSApp.activate()
        NSApp.runModal(for: panel)
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        panel.contentView = nil
        if window?.isVisible != true { NSApp.deactivate() }
        return result
    }

    @objc private func requestPermissions() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
        }
        refreshPermissions()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showAlert(_ title: String, details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        NSApp.activate()
        alert.runModal()
    }
}
