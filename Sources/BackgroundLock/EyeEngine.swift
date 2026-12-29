import Foundation

struct EyeRules: Codable, Equatable {
    enum Mode: String, Codable {
        case smart, continuous, fixed
        static let choices: [(String, Self)] = [
            ("eye.smart", .smart), ("eye.continuous", .continuous), ("eye.fixed", .fixed)
        ]
    }
    enum Style: String, Codable { case mini, full, notification }
    enum Skip: String, Codable { case button, challenge, hidden }
    enum Theme: String, Codable { case lake, system, light, dark, photo }

    var enabled = false
    var reminders = true
    var workMinutes = 60
    var restSeconds = 300
    var repeatMinutes = 5
    var mode = Mode.smart
    // nil is the default for settings written before the idle threshold was adjustable.
    var idleSeconds: Int?
    var idleGrace: Int { min(180, max(5, idleSeconds ?? 60)) }
    var fullIdleMinutes: Int? // Older saved plans use whole minutes.
    var fullIdleSeconds: Int?
    var fasterIdleSeconds: Int?
    var idleResetRange: ClosedRange<Int> { (idleGrace + 2)...3600 }
    var idleReset: Int {
        let legacy = fullIdleMinutes.map { min(60, max(idleGrace / 60 + 1, $0)) * 60 }
        return min(3600, max(idleResetRange.lowerBound, fullIdleSeconds ?? legacy ?? 600))
    }
    var recoverySeconds: Int { idleReset - idleGrace }
    var fasterRange: ClosedRange<Int> { (idleGrace + 1)...(idleReset - 1) }
    var fasterAfter: Int {
        let preferred = fasterIdleSeconds ?? min(300, idleGrace + recoverySeconds / 2)
        return min(fasterRange.upperBound, max(fasterRange.lowerBound, preferred))
    }

    // Missing fields in pre-0.8.2 preferences must not invalidate the other settings.
    var limitEnabled: Bool?
    var limitMinutes: Int?
    var fixed: Bool { mode == .fixed }
    var usesLimit: Bool { !fixed && (limitEnabled ?? true) }
    var showsNext: Bool { barNext ?? fixed }
    var showsDockFatigue: Bool { dock && !fixed }
    var maximumMinutes: Int { min(1440, max(1, limitMinutes ?? max(90, workMinutes))) }
    var pointer = true
    var keyboard = true
    var screenChanges = false
    var style = Style.mini
    var allDisplays = true
    var advance = true
    var sound = false
    var skip = Skip.button
    var theme = Theme.lake
    // The original Chinese default was saved in user preferences before localization.
    static let defaultMessage = "放松一下，看看远处"
    var message = Self.defaultMessage
    @MainActor var displayMessage: String {
        message == Self.defaultMessage ? tr("eye.default") : message
    }
    @MainActor var reminder: String {
        message.isEmpty ? tr("eye.fallback") : displayMessage
    }
    var showUsage = true
    var daily = false
    var firstHours = 8
    var secondHours = 12
    var barFatigue = true
    var barUsage = false
    var barCount = false
    var barNext: Bool?
    var dock = false
    var shortcuts = false

    // Persisted settings can predate the current UI ranges.
    mutating func validate() {
        workMinutes = min(240, max(1, workMinutes))
        restSeconds = min(3600, max(10, restSeconds))
        repeatMinutes = min(120, max(1, repeatMinutes))
        firstHours = min(23, max(1, firstHours))
        secondHours = min(24, max(firstHours + 1, secondHours))
        message = String(message.prefix(48))
    }

    var workSeconds: Int { max(1, workMinutes) * 60 }
    @MainActor var duration: String { Self.duration(restSeconds) }

    @MainActor static func duration(_ restSeconds: Int) -> String {
        if restSeconds < 60 { return tr("time.seconds", restSeconds) }
        if restSeconds % 60 == 0 { return tr("time.rest", restSeconds / 60) }
        return tr("time.mixed", restSeconds / 60, restSeconds % 60)
    }
}

struct EyeMinute: Codable {
    var use = 0
    var peak = 0
    var percentage = 0
    // Optional for days recorded before fixed intervals existed.
    var fixed: Bool?
}

struct EyeDay: Codable {
    let start: Date
    var usage = 0
    var peak = 0
    var reminders = 0
    var popups = 0
    var completed = 0
    var skipped = 0
    var deferred: Int?
    var countedBreaks: Int { popups - (deferred ?? 0) }
    var alertedHours: Set<Int> = []
    // Epoch minute keys keep repeated civil hours separate across daylight saving changes.
    var minutes: [Int: EyeMinute] = [:]

    var completionRate: Int? {
        countedBreaks > 0 ? Int((100 * Double(completed) / Double(countedBreaks)).rounded()) : nil
    }

    mutating func record(from start: Date, seconds: Int, working: Bool,
                         initial: Double, workSeconds: Int, recovery: EyeRecovery? = nil, fixed: Bool = false) {
        var offset = 0
        let untilPeak = fixed ? 0 : Int(ceil(max(0, (1 - initial) * Double(workSeconds) - 0.000001)))
        while offset < seconds {
            let second = Int(start.timeIntervalSince1970) + offset
            let count = min(seconds - offset, 60 - second % 60)
            let peakTime = working && !fixed ? max(0, offset + count - max(offset, untilPeak)) : 0
            let work = working ? count : 0
            usage += work
            peak += peakTime
            var sample = minutes[second / 60] ?? EyeMinute()
            sample.use += work
            sample.peak += peakTime
            sample.fixed = fixed ? true : nil
            if fixed {
                sample.percentage = 0
            } else {
                let fatigue = recovery?.value(after: offset + count)
                    ?? (initial + Double(offset + count) / Double(workSeconds))
                sample.percentage = EyeEngine.percent(fatigue)
            }
            minutes[second / 60] = sample
            offset += count
        }
    }
}

enum EyeQuickActions {
    static let breaks = [1, 3, 5, 10]
    static let pauses = [5, 10, 30, 60, 120, 300, 0]

    @MainActor static func label(_ minutes: Int) -> String {
        if minutes == 0 { return tr("eye.nextDay") }
        if minutes.isMultiple(of: 60) { return tr("eye.hours", minutes / 60) }
        return tr("time.rest", minutes)
    }

    static func pauseDeadline(minutes: Int, from date: Date, calendar: Calendar = .current) -> Date {
        if minutes == 0 { return calendar.dateInterval(of: .day, for: date)!.end }
        return date.addingTimeInterval(Double(minutes) * 60)
    }
}

struct EyeBreak: Equatable, Identifiable {
    var id: Date { start }
    let start: Date
    let end: Date
    let style: EyeRules.Style
    let challenge: Int
    var automatic = true
    var reachedLimit = false
    var duration: Int { Int(end.timeIntervalSince(start)) }
    func remaining(_ date: Date) -> Int { max(0, Int(ceil(end.timeIntervalSince(date)))) }
}

/// Anchor each uninterrupted idle period once. Applying the curve to the
/// previous sample instead would make recovery depend on polling frequency.
struct EyeRecovery: Codable {
    let initial: Double
    let duration: Int
    // nil denotes a timed break or absence. Old checkpoints lack the new anchor.
    let slowSeconds: Int?
    var elapsed = 0

    func value(after seconds: Int) -> Double {
        let time = min(duration, elapsed + seconds)
        guard let slowSeconds else {
            let remaining = Double(duration - time) / Double(duration)
            return initial * remaining * remaining
        }
        // Quiet input can mean reading. Credit just 1/3600 of the starting
        // load per second, then spread what remains over the second phase.
        let slow = min(time, slowSeconds)
        let residual = initial * (1 - Double(slow) / 3600)
        return residual * Double(duration - time) / Double(duration - slow)
    }
}

struct EyeCheckpoint: Codable {
    var date: Date
    var fatigue = 0.0
    var usedSinceRest: Int?
    // Time resting or away in fixed mode. A missing value identifies a fatigue-based checkpoint.
    var fixedRestSeconds: Int?
    var recovery: EyeRecovery?
    var pauseUntil: Date?
    var repeatAfter: Date?
    var snoozedUntil: Date?
    var warned = false
}

/// Explicit breaks and away intervals take
/// precedence over activity, including input generated by automation behind a curtain.
struct EyeEngine {
    enum Event: Equatable { case advance, reminder, daily(Int), finished }
    private(set) var clock: EyeCheckpoint
    private(set) var day: EyeDay
    private(set) var currentBreak: EyeBreak?
    private let calendar: Calendar
    var archived: [EyeDay] = []

    init(now: Date, day: EyeDay? = nil, calendar: Calendar = .current) {
        self.calendar = calendar
        clock = EyeCheckpoint(date: Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)))
        self.day = day ?? EyeDay(start: calendar.startOfDay(for: now))
    }

    static func percent(_ fraction: Double) -> Int {
        min(100, max(0, Int(floor(fraction * 100 + 0.000001))))
    }

    var percent: Int { Self.percent(clock.fatigue) }
    var accumulatedSeconds: Int { clock.usedSinceRest ?? 0 }

    /// Entering or leaving fixed mode starts a fresh cycle without changing daily totals.
    mutating func syncMode(_ rules: EyeRules) {
        guard rules.fixed != (clock.fixedRestSeconds != nil) else { return }
        resetAfterRest()
        clock.fixedRestSeconds = rules.fixed ? 0 : nil
    }

    func reachedLimit(_ rules: EyeRules) -> Bool {
        rules.usesLimit && accumulatedSeconds >= rules.maximumMinutes * 60
    }

    mutating func restore(_ saved: EyeCheckpoint, rules: EyeRules) {
        // If the clock moved back before restart, don't account the same saved minutes twice.
        if saved.date > clock.date {
            guard calendar.isDate(saved.date, inSameDayAs: day.start), !day.minutes.isEmpty else { return }
            clock.date = Date(timeIntervalSince1970: floor(saved.date.timeIntervalSince1970))
        }
        let elapsed = max(0, clock.date.timeIntervalSince(saved.date))
        clock.pauseUntil = saved.pauseUntil.flatMap { $0 > clock.date ? $0 : nil }
        syncMode(rules)
        guard rules.fixed == (saved.fixedRestSeconds != nil) else { return }
        clock.fatigue = rules.fixed ? 0 : max(0, min(1, saved.fatigue))
        clock.usedSinceRest = min(Int.max / 2, max(0, saved.usedSinceRest ?? 0))
        if rules.mode == .smart, let recovery = saved.recovery,
           recovery.duration == rules.recoverySeconds, recovery.slowSeconds == rules.fasterAfter - rules.idleGrace,
           (0..<recovery.duration).contains(recovery.elapsed), (0...1).contains(recovery.initial) {
            clock.recovery = recovery
        }
        clock.repeatAfter = saved.repeatAfter
        clock.snoozedUntil = saved.snoozedUntil
        let gap = Int(min(elapsed, 3600))
        if rules.fixed {
            clock.fixedRestSeconds = min(3600, max(0, saved.fixedRestSeconds ?? 0))
            fixedAbsence(seconds: gap, rules: rules)
        } else if gap >= rules.idleReset {
            // A brief restart is unobserved time, not a confirmed break.
            resetAfterRest()
        }
        clock.warned = saved.warned && remaining(rules) <= 60
    }

    func remaining(_ rules: EyeRules) -> Int {
        if rules.fixed { return max(0, rules.workSeconds - accumulatedSeconds) }
        let natural = max(0, Int(ceil((1 - clock.fatigue) * Double(rules.workSeconds) - 0.000001)))
        guard rules.usesLimit else { return natural }
        return min(natural, max(0, rules.maximumMinutes * 60 - accumulatedSeconds))
    }

    /// Estimate under continued use. Activity pauses and recovery move this deadline.
    func nextReminder(_ rules: EyeRules) -> Date? {
        guard rules.enabled, rules.reminders, currentBreak == nil else { return nil }
        let limit = clock.date.addingTimeInterval(Double(remaining(rules)))
        let next = clock.snoozedUntil ?? max(limit, clock.repeatAfter ?? .distantPast)
        return max(clock.date, next, clock.pauseUntil ?? .distantPast)
    }

    func canSnooze(_ rules: EyeRules) -> Bool {
        currentBreak?.automatic == true && rules.enabled && rules.reminders && rules.skip == .button &&
            (rules.fixed || clock.fatigue > 0 || reachedLimit(rules)) && clock.pauseUntil == nil
    }

    mutating func snooze(_ rules: EyeRules) {
        guard canSnooze(rules), let session = currentBreak else { return }
        if session.style != .notification {
            if let index = archived.lastIndex(where: { $0.start == calendar.startOfDay(for: session.start) }) {
                archived[index].deferred = (archived[index].deferred ?? 0) + 1
            } else {
                day.deferred = (day.deferred ?? 0) + 1
            }
        }
        currentBreak = nil
        clock.repeatAfter = nil
        clock.snoozedUntil = clock.date.addingTimeInterval(300)
    }

    mutating func pause(until date: Date?) { clock.pauseUntil = date }

    mutating func start(_ rules: EyeRules, manual: Bool = false, minutes: Int? = nil) {
        guard rules.enabled, currentBreak == nil else { return }
        syncMode(rules)
        let style = manual && rules.style == .notification ? EyeRules.Style.mini : rules.style
        day.reminders += 1
        clock.snoozedUntil = nil
        clock.repeatAfter = rules.fixed ? nil : clock.date.addingTimeInterval(Double(rules.repeatMinutes * 60))
        // Notification-only fixed breaks keep time without opening a panel or claiming completion.
        guard style != .notification || rules.fixed else { return }
        if style != .notification { day.popups += 1 }
        var duration = rules.restSeconds
        if manual, let minutes, EyeQuickActions.breaks.contains(minutes) {
            duration = minutes * 60
        }
        // A one-off break owns its duration without changing the saved plan.
        if rules.fixed { clock.fixedRestSeconds = 0 }
        clock.recovery = nil
        currentBreak = EyeBreak(start: clock.date, end: clock.date.addingTimeInterval(Double(duration)),
                                style: style, challenge: Int.random(in: 11...79), automatic: !manual,
                                reachedLimit: !manual && reachedLimit(rules))
    }

    mutating func skip(_ rules: EyeRules, answer: Int? = nil) {
        guard let session = currentBreak, rules.skip != .hidden else { return }
        if rules.skip == .challenge && answer != session.challenge + 17 { return }
        interrupt()
        if rules.fixed {
            if session.automatic { resetAfterRest() }
            return
        }
        clock.repeatAfter = clock.fatigue == 0 && !reachedLimit(rules)
            ? nil : clock.date.addingTimeInterval(Double(rules.repeatMinutes * 60))
    }

    mutating func interrupt() {
        guard let session = currentBreak else { return }
        currentBreak = nil
        guard session.style != .notification else { return }
        if let index = archived.lastIndex(where: { calendar.isDate($0.start, inSameDayAs: session.start) }) {
            archived[index].skipped += 1
        } else { day.skipped += 1 }
    }

    /// Call at input sampling boundaries and before changes of mode or screen state.
    mutating func advance(to now: Date, active: Bool, away: Bool, available: Bool,
                          rules: EyeRules) -> [Event] {
        guard rules.enabled else {
            interrupt()
            clock = EyeCheckpoint(date: now)
            return []
        }
        syncMode(rules)
        var events: [Event] = []
        // Never re-bill the same wall-clock interval or roll a saved day backwards.
        if now < clock.date { interrupt(); return [] }
        if away { interrupt() }
        if let end = clock.pauseUntil, now >= end { clock.pauseUntil = nil }
        // Fixed time needs no input sample. Explicit sleep/lock events still take priority.
        // Bound clock jumps so a bad wall clock cannot generate years of minute records.
        let gap = now.timeIntervalSince(clock.date)
        let maxGap: TimeInterval = rules.fixed ? 86400 : 3600
        // A delayed timer can span both the end of a break and fresh activity.
        // Settle the countdown at its deadline before charging the remainder.
        if let end = currentBreak?.end, end > clock.date, end < now, gap <= maxGap {
            events += advance(to: end, active: false, away: false, available: false, rules: rules)
            events += advance(to: now, active: active && gap <= 90, away: false,
                              available: available, rules: rules)
            return events
        }
        let working = !away && currentBreak == nil && gap > 0 && (rules.fixed || (active && gap <= 90))
        if gap > maxGap {
            interrupt()
            resetAfterRest()
            clock.date = now
        }
        while now.timeIntervalSince(clock.date) >= 1 {
            rollDay(at: clock.date)
            let midnight = calendar.date(byAdding: .day, value: 1, to: day.start)!
            let seconds = Int(min(now, midnight).timeIntervalSince(clock.date))
            guard seconds > 0 else { break }
            let initial = clock.fatigue
            let recovery: EyeRecovery?
            if working {
                recovery = nil
                clock.recovery = nil
                clock.usedSinceRest = accumulatedSeconds + seconds
                if rules.fixed {
                    clock.fixedRestSeconds = 0
                } else {
                    clock.fatigue = min(1, clock.fatigue + Double(seconds) / Double(rules.workSeconds))
                    if percent == 100 { clock.fatigue = 1 }
                }
            } else if rules.fixed {
                recovery = nil
                if away {
                    fixedAbsence(seconds: seconds, rules: rules)
                } else if let session = currentBreak {
                    // If the screen locks mid-break, time already rested still counts.
                    clock.fixedRestSeconds = Int(clock.date.timeIntervalSince(session.start)) + seconds
                }
            } else {
                let idle = !away && currentBreak == nil && rules.mode == .smart
                recovery = recover(seconds: seconds, idle: idle, rules: rules)
            }
            day.record(from: clock.date, seconds: seconds, working: working, initial: initial,
                       workSeconds: rules.workSeconds, recovery: recovery, fixed: rules.fixed)
            clock.date.addTimeInterval(Double(seconds))
        }
        if let session = currentBreak, now >= session.end {
            complete(session)
            events.append(.finished)
        }
        rollDay(at: now)
        guard working, available, rules.reminders, clock.pauseUntil == nil else { return events }
        if rules.daily {
            for hours in [rules.firstHours, rules.secondHours] where day.usage >= hours * 3600 {
                if day.alertedHours.insert(hours).inserted { events.append(.daily(hours)) }
            }
        }
        if let delayed = clock.snoozedUntil, now < delayed { return events }
        if clock.snoozedUntil != nil || (remaining(rules) == 0 && (clock.repeatAfter.map({ now >= $0 }) ?? true)) {
            start(rules)
            events.append(.reminder)
        } else if rules.advance, rules.style != .notification, rules.workMinutes > 1,
                  (!rules.usesLimit || rules.maximumMinutes > 1),
                  !clock.warned, (1...60).contains(remaining(rules)),
                  clock.repeatAfter.map({ now.addingTimeInterval(60) >= $0 }) ?? true {
            clock.warned = true
            events.append(.advance)
        }
        return events
    }

    private mutating func fixedAbsence(seconds: Int, rules: EyeRules) {
        let total = (clock.fixedRestSeconds ?? 0) + seconds
        if total >= rules.restSeconds { resetAfterRest() }
        else { clock.fixedRestSeconds = total }
    }

    @discardableResult
    private mutating func recover(seconds: Int, idle: Bool, rules: EyeRules) -> EyeRecovery {
        let duration = idle ? rules.recoverySeconds : (currentBreak?.duration ?? rules.restSeconds)
        let slow = idle ? rules.fasterAfter - rules.idleGrace : nil
        var start = EyeRecovery(initial: clock.fatigue, duration: duration, slowSeconds: slow)
        if let previous = clock.recovery, previous.duration == duration, previous.slowSeconds == slow {
            start = previous
        }
        if start.elapsed + seconds >= start.duration {
            resetAfterRest()
        } else {
            clock.fatigue = start.value(after: seconds)
            var continued = start
            continued.elapsed += seconds
            clock.recovery = continued
            if remaining(rules) > 60 { clock.warned = false }
        }
        return start
    }

    private mutating func resetAfterRest() {
        clock.fatigue = 0
        clock.usedSinceRest = 0
        if clock.fixedRestSeconds != nil { clock.fixedRestSeconds = 0 }
        clock.recovery = nil
        clock.warned = false
        clock.repeatAfter = nil
        clock.snoozedUntil = nil
    }

    private mutating func rollDay(at date: Date) {
        let start = calendar.startOfDay(for: date)
        guard day.start != start else { return }
        archived.append(day)
        day = EyeDay(start: start)
    }

    private mutating func complete(_ session: EyeBreak) {
        resetAfterRest()
        currentBreak = nil
        guard session.style != .notification else { return }
        // The denominator and numerator belong to the same day even across midnight.
        if let index = archived.lastIndex(where: { calendar.isDate($0.start, inSameDayAs: session.start) }) {
            archived[index].completed += 1
        } else {
            day.completed += 1
        }
    }
}

enum BreakPlan: CaseIterable {
    case short, focus, long

    @MainActor var title: String {
        switch self {
        case .short: return tr("rules.short")
        case .focus: return tr("focus.plan25")
        case .long: return tr("rules.long")
        }
    }

    func applying(to current: EyeRules) -> EyeRules {
        var rules = current
        switch self {
        case .short: (rules.workMinutes, rules.restSeconds) = (20, 20)
        case .focus: (rules.workMinutes, rules.restSeconds) = (25, 300)
        case .long: (rules.workMinutes, rules.restSeconds) = (60, 300)
        }
        return rules
    }
}
