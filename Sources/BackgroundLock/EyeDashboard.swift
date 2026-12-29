import SwiftUI

struct EyeDashboard: View {
    @Bindable var monitor: EyeMonitor
    let artwork: Artwork

    var body: some View {
        VStack(spacing: 0) {
            switch monitor.page {
            case .today, .cover:
                EyeToday(monitor: monitor, artwork: artwork)
            case .rules:
                EyeSettings(monitor: monitor, artwork: artwork)
            case .history:
                EyeTrends(monitor: monitor)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .alert(tr("eye.notice"), isPresented: Binding(get: { monitor.issue != nil },
                                           set: { if !$0 { monitor.issue = nil } })) {
            Button(tr("eye.ok")) { monitor.issue = nil }
        } message: { Text(monitor.issue?.message ?? "") }
    }
}

private struct EyeToday: View {
    @Bindable var monitor: EyeMonitor
    let artwork: Artwork
    private var rules: EyeRules { monitor.rules }
    private var engine: EyeEngine { monitor.engine }

    var body: some View {
        VStack(spacing: 0) {
            PanelHeading(title: "eye.title") {
                Toggle(tr("eye.enable"), isOn: $monitor.rules.enabled)
                    .toggleStyle(.switch).font(.system(size: 13, weight: .medium))
            }
            HStack(spacing: 18) {
                focus.frame(width: 286)
                VStack(spacing: 16) {
                    DayReport(monitor: monitor)
                    quickSettings
                }
            }.padding(.horizontal, 28).padding(.bottom, 24)
        }
    }

    private var focus: some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        return VStack(spacing: 0) {
            Label(status, systemImage: engine.currentBreak == nil ? "eye" : "cup.and.saucer")
                .font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 14)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                dial(at: monitor.currentDate)
            }
            Spacer(minLength: 14)
            VStack(spacing: 7) {
                if rules.enabled && (rules.usesLimit || (rules.fixed && rules.reminders)) && engine.currentBreak == nil {
                    Text(tr("focus.accumulated", engine.accumulatedSeconds / 60, rules.fixed ? rules.workMinutes : rules.maximumMinutes))
                        .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                }
                Text(hint).font(.system(size: 13)).lineLimit(3).foregroundStyle(.white.opacity(0.84))
            }
            .multilineTextAlignment(.center).minimumScaleFactor(0.85)
            .frame(height: 64)
            Spacer(minLength: 14)
            controls.frame(height: 90)
        }
        .padding(22).padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background {
            ZStack {
                if let image = artwork.portrait {
                    Image(nsImage: image).resizable().scaledToFill()
                }
                LinearGradient(stops: [
                    .init(color: Veil.background.opacity(0.47), location: 0),
                    .init(color: Veil.background.opacity(0.16), location: 0.45),
                    .init(color: Veil.background.opacity(0.85), location: 0.72),
                    .init(color: Veil.background.opacity(0.96), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }.allowsHitTesting(false)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.13)).allowsHitTesting(false))
    }

    private func dial(at now: Date) -> some View {
        let session = engine.currentBreak
        let progress = session.map {
            min(1, Double($0.remaining(now)) / max(1, $0.end.timeIntervalSince($0.start)))
        } ?? (rules.fixed ? min(1, Double(engine.accumulatedSeconds) / Double(rules.workSeconds)) : engine.clock.fatigue)
        let due = engine.nextReminder(rules)
        let running = monitor.working || rules.mode != .smart || engine.clock.snoozedUntil != nil
        let reference = running ? now : engine.clock.date
        let seconds = session?.remaining(now) ?? due.map { max(0, Int(ceil($0.timeIntervalSince(reference)))) }
        let caption = !rules.enabled ? "rules.work" :
            session != nil ? "eye.resting" : seconds == nil ? (rules.fixed ? "history.usage" : "eye.fatigue") : "focus.next"
        let load = idleRecovery == nil ? String(engine.percent) :
            String(format: "%.1f", locale: Localization.shared.locale, engine.clock.fatigue * 100)
        let value = !rules.enabled ? EyeTime.countdown(rules.workSeconds) :
            seconds.map(EyeTime.countdown) ?? (rules.fixed ? EyeTime.short(engine.day.usage) : "\(load)%")
        let detail = !rules.enabled || session != nil || rules.fixed ? tr("focus.duration", EyeRules.duration(session?.duration ?? rules.restSeconds)) :
            due == nil ? tr("focus.tracking") : tr("focus.percent", load)
        let atLimit = !rules.fixed && engine.percent == 100 && session == nil
        let colors = atLimit ? [Veil.gold, Veil.gold] : [Veil.accent, Veil.lilac, Veil.accent]
        return ZStack {
            Circle().fill(Veil.background.opacity(0.45))
            Circle().stroke(.white.opacity(0.17), lineWidth: 5)
            Circle().trim(from: 0, to: progress)
                .stroke(AngularGradient(colors: colors, center: .center),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if progress > 0 {
                Circle().fill(.white).frame(width: 10, height: 10)
                    .shadow(color: Veil.accent, radius: 5)
                    .offset(y: -110).rotationEffect(.degrees(360 * progress))
            }
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                for minute in 0..<60 {
                    let major = minute.isMultiple(of: 5)
                    var tick = Path()
                    tick.move(to: CGPoint(x: 0, y: -99))
                    tick.addLine(to: CGPoint(x: 0, y: major ? -92 : -96))
                    context.stroke(tick, with: .color(.white.opacity(major ? 0.66 : 0.29)), lineWidth: 1)
                    context.rotate(by: .degrees(6))
                }
            }.accessibilityHidden(true)
            VStack(spacing: 7) {
                Text(tr(caption)).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.82))
                Text(value)
                    .font(.system(size: 48, weight: .medium, design: .rounded)).tracking(-1)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
                Text(detail).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(atLimit ? Veil.gold : Veil.accent)
            }
            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.80)
            .frame(width: 160)
        }.frame(width: 220, height: 220)
    }

    private var idleRecovery: EyeRecovery? {
        guard rules.mode == .smart, engine.accumulatedSeconds > 0,
              let recovery = engine.clock.recovery, recovery.slowSeconds != nil else { return nil }
        return recovery
    }

    private var status: String {
        if !rules.enabled { return tr("eye.off") }
        if engine.currentBreak != nil { return tr("eye.resting") }
        if !rules.reminders { return tr("focus.tracking") }
        if engine.clock.pauseUntil != nil { return tr("focus.paused") }
        if engine.clock.snoozedUntil != nil { return tr("focus.delayed") }
        if rules.mode != .smart || monitor.working { return tr("focus.active") }
        if let recovery = idleRecovery, let slow = recovery.slowSeconds {
            return tr(recovery.elapsed < slow ? "focus.slow" : "focus.faster")
        }
        return tr(engine.accumulatedSeconds == 0 && engine.percent == 0 ? "focus.pending" : "focus.idleNow")
    }

    private var hint: String {
        if !rules.enabled { return tr("focus.off") }
        if engine.currentBreak != nil { return rules.reminder }
        if !rules.reminders { return tr("eye.tracking") }
        if let date = engine.clock.pauseUntil {
            return tr(Calendar.current.isDateInToday(date) ? "eye.until" : "eye.tomorrow",
                      MoonlightClock.digits(for: date))
        }
        if rules.mode == .smart && !rules.pointer && !rules.keyboard && !rules.screenChanges {
            return tr("rules.noSignals")
        }
        if let delay = engine.clock.snoozedUntil { return tr("focus.nextAt", MoonlightClock.digits(for: delay)) }
        if let recovery = idleRecovery {
            return tr("focus.recovering", EyeTime.countdown(recovery.duration - recovery.elapsed))
        }
        if !monitor.working && rules.mode == .smart { return tr("focus.whileIdle") }
        guard let due = engine.nextReminder(rules) else { return tr("focus.hint") }
        return tr(rules.fixed ? "focus.nextAt" : "focus.since", MoonlightClock.digits(for: due))
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 13) {
            if engine.currentBreak != nil {
                if engine.canSnooze(rules) {
                    Button(tr("focus.later")) { monitor.snooze() }.buttonStyle(ActionStyle(primary: true))
                }
                if rules.skip == .button {
                    Button(tr("eye.skip")) { monitor.skip() }.buttonStyle(.plain)
                }
            } else {
                Button {
                    if rules.enabled { monitor.restNow() } else { monitor.rules.enabled = true }
                } label: {
                    Label(rules.enabled ? tr("eye.rest") : tr("eye.enable"), systemImage: "cup.and.saucer")
                }.buttonStyle(ActionStyle(primary: true))
                if !rules.enabled {
                    Button(tr("eye.configure")) { monitor.page = .rules }.buttonStyle(.plain)
                } else if engine.clock.pauseUntil != nil {
                    Button(tr("eye.resume")) { monitor.pause(minutes: nil) }.buttonStyle(.plain)
                } else {
                    Menu(tr("eye.pause")) {
                        ForEach(EyeQuickActions.pauses, id: \.self) { interval in
                            Button(EyeQuickActions.label(interval)) {
                                monitor.pause(minutes: interval)
                            }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().tint(Veil.accent).disabled(!rules.reminders)
                }
            }
        }
    }

    private var quickSettings: some View {
        VStack(spacing: 13) {
            HStack {
                Label(tr("focus.scheme"), systemImage: "timer")
                    .font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 6)
                Button { monitor.page = .rules } label: {
                    HStack(spacing: 5) {
                        Text(tr("eye.settings"))
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }.foregroundStyle(Veil.accent)
                }.buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                Segments(title: "rules.mode", selection: $monitor.rules.mode, choices: EyeRules.Mode.choices)
                Menu {
                    ForEach(BreakPlan.allCases, id: \.self) { plan in
                        Button(plan.title) { monitor.rules = plan.applying(to: rules) }
                    }
                    Divider()
                    Button(tr("focus.edit")) { monitor.page = .rules }
                } label: {
                    Text(tr("focus.preset", rules.workMinutes, rules.duration))
                }.menuStyle(.borderlessButton).fixedSize().tint(Veil.text)
            }
        }.padding(19).eyeCard().disabled(engine.currentBreak != nil)
    }
}

private struct DayReport: View {
    let monitor: EyeMonitor
    @State private var selected: Date?
    @State private var loaded: EyeDay?
    @State private var hourly = true
    @State private var calendarOpen = false

    private var today: Date { monitor.engine.day.start }
    private var date: Date { selected ?? today }
    private var day: EyeDay {
        guard date != today else { return monitor.engine.day }
        if let loaded, loaded.start == date { return loaded }
        return EyeDay(start: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 6) {
                Text(tr("focus.day")).font(.system(size: 17, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.78)
                Spacer(minLength: 1)
                dateControl
            }
            HStack(spacing: 12) {
                metric("history.usage", EyeTime.short(day.usage), "clock", Veil.accent)
                if !monitor.rules.fixed { metric("eye.peak", EyeTime.short(day.peak), "sun.max", Veil.gold) }
                metric("eye.rate", day.completionRate.map { "\($0)%" } ?? "—", "checkmark.circle", Veil.mint)
            }.padding(.vertical, 3)
            HStack(spacing: 5) {
                Text(tr("focus.compliance", day.completed, day.countedBreaks))
                Spacer(minLength: 0)
                Text(tr("focus.snoozed", day.deferred ?? 0))
                Spacer(minLength: 0)
                Text(tr("eye.skipped", day.skipped))
            }
            .font(.system(size: 12)).foregroundStyle(Veil.dim)
            .lineLimit(1).minimumScaleFactor(0.8)
            Divider()
            HStack {
                Text(comparison).font(.system(size: 12)).foregroundStyle(Veil.dim)
                    .lineLimit(2).minimumScaleFactor(0.86)
                Spacer(minLength: 4)
                if monitor.rules.fixed {
                    Text(tr("focus.hourly")).foregroundStyle(Veil.dim)
                } else {
                    Segments(title: "history.unit", selection: $hourly,
                             choices: [("focus.hourly", true), ("eye.graph", false)]).frame(width: 216)
                }
            }
            DayPlot(day: day, hourly: hourly || monitor.rules.fixed, fixed: monitor.rules.fixed)
                .id(date).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20).eyeCard()
        .task(id: date) {
            let requested = date
            guard requested != today else { loaded = nil; return }
            let result = await monitor.readDay(requested)
            if !Task.isCancelled && date == requested { loaded = result }
        }
    }

    private func move(_ offset: Int) {
        if let new = Calendar.current.date(byAdding: .day, value: offset, to: date) {
            selected = new >= today ? nil : new
        }
    }

    private var comparison: String {
        guard date == today else { return day.start.formatted(.dateTime.month().day().weekday().locale(Localization.shared.locale)) }
        guard let yesterday = monitor.yesterday else { return tr("eye.yesterday") }
        let change = day.usage - yesterday
        return change == 0 ? tr("eye.same") : tr(change > 0 ? "eye.more" : "eye.less", EyeTime.short(abs(change)))
    }

    private var dateControl: some View {
        HStack(spacing: 2) {
            Button { move(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 26, height: 28)
                    .contentShape(Rectangle()).pointerHighlight()
            }.accessibilityLabel(tr("focus.previous")).help(tr("focus.previous"))
            Button { calendarOpen.toggle() } label: {
                Label(date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)
                    .locale(Localization.shared.locale)), systemImage: "calendar")
                    .lineLimit(1).fixedSize().padding(.horizontal, 7)
                    .frame(height: 28).contentShape(Rectangle()).pointerHighlight()
            }
            .popover(isPresented: $calendarOpen) {
                DatePicker(tr("history.range"), selection: Binding(
                    get: { date }, set: { selected = Calendar.current.startOfDay(for: $0); calendarOpen = false }
                ), in: ...today, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().padding(14)
            }
            Button { move(1) } label: {
                Image(systemName: "chevron.right").frame(width: 26, height: 28)
                    .contentShape(Rectangle()).pointerHighlight()
            }.accessibilityLabel(tr("focus.nextDay")).help(tr("focus.nextDay"))
                .disabled(date >= today).opacity(date >= today ? 0.4 : 1)
            Button(tr("focus.today")) { selected = nil }.fixedSize()
                .foregroundStyle(date >= today ? Veil.dim : Veil.accent)
                .padding(.horizontal, 9).frame(height: 27).insetControl().disabled(date >= today)
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
    }

    private func metric(_ title: String, _ value: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(color)
                Text(tr(title)).foregroundStyle(Veil.dim).lineLimit(1).minimumScaleFactor(0.8)
            }.font(.system(size: 12.5, weight: .medium))
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.72)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
