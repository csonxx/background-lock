import SwiftUI
import ApplicationServices
import Carbon.HIToolbox
import UniformTypeIdentifiers

@MainActor @Observable
final class EyeMonitor: NSObject {
    enum Absence: Hashable { case cover, sleep, display, session, screenLock }
    enum Page { case cover, today, rules, history }
    var page = Page.cover {
        didSet {
            if attached && !rules.enabled && !Calendar.current.isDateInToday(engine.day.start) { loadToday() }
        }
    }
    var rules = EyeRules() {
        didSet {
            guard attached, rules != oldValue else { return }
            reconfigure(previous: oldValue)
        }
    }
    private(set) var engine: EyeEngine

    private let readDate: () -> Date

    init(engine: EyeEngine = EyeEngine(now: Date()), readDate: @escaping () -> Date = Date.init) {
        self.engine = engine
        self.readDate = readDate
        super.init()
    }
    private(set) var working = false
    @ObservationIgnored private var activity = ActivityWindow()
    @ObservationIgnored private var lastWrite = Date.distantPast

    private(set) var yesterday: Int?
    private(set) var notificationAllowed = false
    private(set) var visualUnavailable = false
    private(set) var photo: NSImage?
    private(set) var history: [EyeSummary] = []
    private(set) var loading = false
    // An error may be raised before the user switches languages and opens Eye Breaks.
    struct Issue {
        let key: String
        var count: Int? = nil

        @MainActor var message: String {
            if let count { return tr(key, count) }
            return tr(key)
        }
    }
    var issue: Issue?
    @ObservationIgnored private var attached = false
    @ObservationIgnored private var away: Set<Absence> = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let signals = VisualActivity()
    @ObservationIgnored private var reminders: EyeReminders?
    @ObservationIgnored private var shortcuts: EyeShortcuts?
    @ObservationIgnored private var artwork: Artwork?
    @ObservationIgnored private var update: (() -> Void)?
    @ObservationIgnored private let store = EyeHistory.local
    @ObservationIgnored private let settings = UserDefaults.standard
    @ObservationIgnored private var unreadableDay: Date?
    private var photoURL: URL { store.directory.appendingPathComponent("Background") }
    private var now: Date { Date(timeIntervalSince1970: floor(readDate().timeIntervalSince1970)) }

    func attach(artwork: Artwork, onChange: @escaping () -> Void) {
        self.artwork = artwork
        update = onChange
        if let data = settings.data(forKey: "eye.rules"),
           var saved = try? JSONDecoder().decode(EyeRules.self, from: data) {
            saved.validate()
            rules = saved
            photo = NSImage(contentsOf: photoURL)
        }
        loadToday()
        if rules.enabled, let data = settings.data(forKey: "eye.state"),
           let clock = try? JSONDecoder().decode(EyeCheckpoint.self, from: data) {
            engine.restore(clock, rules: rules)
        }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(workspaceChanged), name: name, object: nil)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenLockChanged),
                                                                name: Notification.Name(name), object: nil)
        }
        attached = true
        if rules.enabled { reconfigure(previous: rules, startup: true) }
    }

    var isAway: Bool { !away.isEmpty }

    private func loadToday() {
        let date = now
        let today = Calendar.current.startOfDay(for: date)
        yesterday = nil
        do {
            engine = EyeEngine(now: date, day: try store.day(start: today))
            unreadableDay = nil
        } catch {
            engine = EyeEngine(now: date)
            unreadableDay = today
            issue = Issue(key: "error.today")
        }
        if let prior = Calendar.current.date(byAdding: .day, value: -1, to: today) {
            do { yesterday = try store.day(start: prior)?.usage }
            catch { issue = Issue(key: "error.yesterday") }
        }
    }

    @objc private func workspaceChanged(_ note: Notification) {
        switch note.name {
        case NSWorkspace.willSleepNotification: setAway(.sleep, true)
        case NSWorkspace.didWakeNotification: setAway(.sleep, false)
        case NSWorkspace.screensDidSleepNotification: setAway(.display, true)
        case NSWorkspace.screensDidWakeNotification: setAway(.display, false)
        case NSWorkspace.sessionDidResignActiveNotification: setAway(.session, true)
        case NSWorkspace.sessionDidBecomeActiveNotification: setAway(.session, false)
        default: break
        }
    }

    @objc private func screenLockChanged(_ note: Notification) {
        setAway(.screenLock, note.name.rawValue == "com.apple.screenIsLocked")
    }

    func setAway(_ source: Absence, _ value: Bool) {
        guard value != away.contains(source) else { return }
        if rules.enabled { tick(force: true, notify: false) }
        let wasAway = isAway
        if value { away.insert(source) } else { away.remove(source) }
        guard rules.enabled else { return }
        if attached && wasAway != isAway { configureShortcuts() }
        signals.reset()
        activity = ActivityWindow()
        working = false
        if !away.isEmpty {
            engine.interrupt()
            reminders?.clear()
        }
        // While the password tap is live, keep history writes off its main run loop.
        // On return, tick() settles elapsed time as rest before removing the absence.
        guard !away.contains(.cover) else { return }
        save()
        update?()
    }

    private func reconfigure(previous: EyeRules, startup: Bool = false) {
        if previous.enabled && !startup &&
            (!rules.enabled || previous.mode != rules.mode || previous.workMinutes != rules.workMinutes ||
             previous.restSeconds != rules.restSeconds || previous.pointer != rules.pointer ||
             previous.keyboard != rules.keyboard || previous.screenChanges != rules.screenChanges ||
             previous.idleGrace != rules.idleGrace || previous.idleReset != rules.idleReset ||
             previous.fasterAfter != rules.fasterAfter ||
             previous.usesLimit != rules.usesLimit || previous.maximumMinutes != rules.maximumMinutes) {
            tick(force: true, notify: false, previous: previous)
            engine.syncMode(rules)
            activity = ActivityWindow()
            working = false
            save()
        }
        settings.set(try? JSONEncoder().encode(rules), forKey: "eye.rules")
        if previous.enabled != rules.enabled || startup {
            timer?.invalidate()
            timer = nil
            if rules.enabled {
                if !startup { loadToday() }
                reminders = EyeReminders()
                checkNotificationPermission()
                let timer = Timer(timeInterval: 1, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
                timer.tolerance = 0.2
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            } else {
                signals.reset()
                reminders?.clear()
                reminders = nil
                _ = engine.advance(to: now, active: false, away: true, available: false, rules: rules)
                save()
            }
        }
        if !rules.reminders && previous.reminders {
            engine.interrupt()
            reminders?.clear()
            save()
        }
        if !rules.screenChanges || rules.mode != .smart { signals.reset(); visualUnavailable = false }
        if startup || previous.showsDockFatigue != rules.showsDockFatigue || previous.enabled != rules.enabled {
            NSApp.setActivationPolicy(rules.enabled && rules.showsDockFatigue ? .regular : .accessory)
        }
        if startup || previous.shortcuts != rules.shortcuts || previous.enabled != rules.enabled ||
            previous.skip != rules.skip {
            configureShortcuts()
        }
        update?()
    }

    private func configureShortcuts() {
        // Merely ignoring the callback still reserves the chord from the foreground app.
        shortcuts?.stop()
        shortcuts = nil
        guard rules.enabled, rules.shortcuts, !isAway else { return }
        let keys = EyeShortcuts()
        if keys.start(allowSkip: rules.skip == .button, { [weak self] command in self?.handleKey(command) }) {
            shortcuts = keys
        } else { issue = Issue(key: "error.shortcut") }
    }

    @objc private func poll() {
        if away.isEmpty { tick() }
    }

    private func tick(force: Bool = false, notify: Bool = true, previous: EyeRules? = nil) {
        let rules = previous ?? self.rules
        guard rules.enabled else { return }
        let date = now
        let interval = date.timeIntervalSince(engine.clock.date)
        let session = engine.currentBreak
        if !force, session == nil, away.isEmpty, rules.mode == .smart, rules.screenChanges {
            signals.sample(at: date)
            if visualUnavailable != signals.unavailable { visualUnavailable = signals.unavailable }
        }
        let pauseEnded = engine.clock.pauseUntil.map { date >= $0 } ?? false
        let sample = engine.clock.date.addingTimeInterval(rules.fixed ? (session == nil ? 5 : 60) : 1)
        let due = engine.nextReminder(rules) ?? .distantFuture
        let next = min(session?.end ?? .distantFuture, sample, due > engine.clock.date ? due : .distantFuture)
        guard force || date >= next || pauseEnded || interval < 0 ||
              !Calendar.current.isDate(date, inSameDayAs: engine.day.start) else { return }

        if interval < 0 && session == nil { return }
        let workInterval = min(interval, date.timeIntervalSince(session?.end ?? engine.clock.date))
        let idle = rules.mode == .smart && away.isEmpty && workInterval > 0
            ? activity.idleRange(at: date, interval: workInterval,
                                 input: EyeSignals.read(visualChange: signals.consume()), rules: rules) : nil
        let active = away.isEmpty && workInterval > 0 && idle?.upperBound != date
        let changed = interval > 0 && working != active
        if changed { working = active }
        let priorDay = engine.day.start
        let oldPercent = engine.percent
        let oldMinute = engine.day.usage / 60
        let available = notify && NSApp.modalWindow == nil && !IsSecureEventInputEnabled() && !NSScreen.screens.isEmpty
        var events = [EyeEngine.Event]()
        if let idle {
            // Settle both sides of an input boundary, even if it fell between polls.
            if idle.lowerBound > engine.clock.date {
                events += engine.advance(to: idle.lowerBound, active: true, away: false,
                                         available: false, rules: rules)
            }
            events += engine.advance(to: idle.upperBound, active: false, away: false,
                                     available: false, rules: rules)
        }
        if idle?.upperBound != date {
            events += engine.advance(to: date, active: active, away: !away.isEmpty,
                                     available: available, rules: rules)
        }
        if session != nil && engine.currentBreak == nil { reminders?.clear() }
        if !events.isEmpty && available && away.isEmpty { deliver(events) }
        // Transition callers persist once after finishing the transition.
        if !force {
            let persist = date.timeIntervalSince(lastWrite) >= 60 || priorDay != engine.day.start ||
                !events.isEmpty || pauseEnded || session != engine.currentBreak
            if persist { save() }
            if persist || changed || oldPercent != engine.percent || oldMinute != engine.day.usage / 60 { update?() }
        }
    }

    private func deliver(_ events: [EyeEngine.Event]) {
        var lines = [String]()
        for event in events {
            switch event {
            case .advance: lines.append(tr("eye.advance"))
            case .daily(let hours): lines.append(tr("eye.daily", hours))
            case .reminder:
                if engine.currentBreak == nil || engine.currentBreak?.style == .notification {
                    let reason = engine.reachedLimit(rules) ? tr("focus.limitReached") + " · " : ""
                    lines.append(reason + rules.reminder + " · " + rules.duration)
                } else { presentBreak() }
            case .finished:
                if rules.sound && rules.style != .notification { NSSound(named: "Glass")?.play() }
            }
        }
        if !lines.isEmpty { reminders?.notice(lines.joined(separator: "\n")) }
    }

    func presentBreak() {
        guard let session = engine.currentBreak, session.style != .notification, away.isEmpty, let artwork else { return }
        signals.reset()
        activity = ActivityWindow()
        working = false
        reminders?.show(session, rules: rules, artwork: artwork, photo: photo, usage: engine.day.usage,
                        snooze: engine.canSnooze(rules) ? { [weak self] in self?.snooze() } : nil) {
            [weak self] answer in self?.skip(answer)
        }
    }

    func restNow(minutes: Int? = nil) {
        guard rules.enabled, away.isEmpty, engine.currentBreak == nil, NSApp.modalWindow == nil,
              !NSScreen.screens.isEmpty else { return }
        guard now >= engine.clock.date else {
            issue = Issue(key: "error.clock")
            return
        }
        guard !IsSecureEventInputEnabled() else {
            issue = Issue(key: "error.secure")
            return
        }
        tick(force: true, notify: false)
        engine.start(rules, manual: true, minutes: minutes)
        presentBreak()
        save()
        update?()
    }

    func snooze() {
        guard engine.canSnooze(rules), away.isEmpty else { return }
        tick(force: true, notify: false)
        engine.snooze(rules)
        if engine.currentBreak == nil { reminders?.clear() }
        save()
        update?()
    }

    func skip(_ answer: Int? = nil) {
        guard engine.currentBreak != nil, away.isEmpty else { return }
        tick(force: true, notify: false)
        engine.skip(rules, answer: answer)
        if engine.currentBreak == nil { reminders?.clear() }
        save()
        update?()
    }

    func pause(minutes: Int?) {
        guard rules.enabled, away.isEmpty, engine.currentBreak == nil else { return }
        let until = minutes.map { EyeQuickActions.pauseDeadline(minutes: $0, from: now) }
        engine.pause(until: until)
        if until != nil { reminders?.clear() }
        save()
        update?()
    }

    func shutdown() {
        guard rules.enabled else { return }
        tick(force: true, notify: false)
        engine.interrupt()
        save()
        timer?.invalidate()
        shortcuts?.stop()
        reminders?.clear()
        signals.reset()
    }

    private func save() {
        guard attached else { return }
        do {
            let rolledDay = !engine.archived.isEmpty
            for day in engine.archived where day.start != unreadableDay {
                try store.save(day)
                yesterday = Calendar.current.isDateInYesterday(day.start) ? day.usage : nil
            }
            if engine.currentBreak == nil { engine.archived.removeAll() }
            guard engine.day.start != unreadableDay else { return }
            try store.save(engine.day)
            lastWrite = engine.clock.date
            if rolledDay && page == .history { loadHistory() }
            settings.set(try JSONEncoder().encode(engine.clock), forKey: "eye.state")
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            issue = Issue(key: "error.stale")
        } catch { issue = Issue(key: "error.historySave") }
    }

    var currentDate: Date { now }

    func readDay(_ date: Date) async -> EyeDay? {
        let store = store
        do {
            return try await Task.detached(priority: .utility) { try store.day(start: date) }.value
        } catch {
            if !Task.isCancelled { issue = Issue(key: "error.history") }
            return nil
        }
    }

    func loadHistory() {
        guard attached, !loading else { return }
        loading = true
        let store = store
        Task {
            defer { loading = false }
            do {
                let (days, skipped) = try await Task.detached(priority: .utility) {
                    var count = 0
                    let days = try store.summaries { _ in count += 1 }
                    return (days, count)
                }.value
                history = days
                if skipped > 0 { issue = Issue(key: "error.skipped", count: skipped) }
            } catch { issue = Issue(key: "error.history") }
        }
    }

    func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = tr("history.file")
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let store = store
        Task {
            do { try await Task.detached(priority: .utility) { try store.export(to: url) }.value }
            catch { issue = Issue(key: "error.export") }
        }
    }

    func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let image = NSImage(data: data), image.isValid else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
            try data.write(to: photoURL, options: .atomic)
            photo = image
            rules.theme = .photo
        } catch { issue = Issue(key: "error.photo") }
    }

    func toggleVisualActivity(_ value: Bool) {
        if value && !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() {
            issue = Issue(key: "error.capture")
            return
        }
        rules.screenChanges = value
    }

    func checkNotificationPermission(request: Bool = false) {
        guard let reminders else { return }
        Task {
            notificationAllowed = await reminders.permission(request: request)
            if request && !notificationAllowed {
                issue = Issue(key: "error.notifications")
            }
        }
    }

    private func handleKey(_ command: UInt32) {
        guard away.isEmpty, NSApp.modalWindow == nil else { return }
        switch command {
        case 1: restNow()
        case 2: if rules.skip == .button { skip() }
        case 3: pause(minutes: engine.clock.pauseUntil == nil ? 30 : nil)
        default: break
        }
    }
}
