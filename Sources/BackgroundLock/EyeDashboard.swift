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
        } message: { Text(monitor.issue ?? "") }
    }
}

extension View {
    func eyeCard() -> some View {
        self.background(Veil.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.075)).allowsHitTesting(false))
    }
}

private struct EyeToday: View {
    @Bindable var monitor: EyeMonitor
    let artwork: Artwork
    private var rules: EyeRules { monitor.rules }
    private var engine: EyeEngine { monitor.engine }

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            focus.frame(width: 290)
            VStack(spacing: 16) {
                DayReport(monitor: monitor)
                quickSettings
            }
        }.padding(.horizontal, 26).padding(.bottom, 24)
    }

    private var focus: some View {
        VStack(spacing: 0) {
            HStack {
                Label(status, systemImage: engine.currentBreak == nil ? "eye" : "cup.and.saucer")
                    .font(.system(size: 14, weight: .medium))
                Spacer()
                Toggle(tr("eye.enable"), isOn: $monitor.rules.enabled)
                    .labelsHidden().toggleStyle(.switch).tint(Veil.accent)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                dial(at: monitor.currentDate)
            }
            Spacer()
            Text(hint)
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center).lineLimit(3)
                .frame(height: 54)
            Spacer(minLength: 12)
            controls.frame(height: 94)
        }
        .padding(21)
        .foregroundStyle(.white)
        .background {
            ZStack {
                if let image = artwork.portrait {
                    Image(nsImage: image).resizable().scaledToFill()
                }
                LinearGradient(colors: [Veil.background.opacity(0.46), Veil.background.opacity(0.2),
                                        Veil.background.opacity(0.96)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.12)))
    }

    private func dial(at now: Date) -> some View {
        let session = engine.currentBreak
        let progress = session.map {
            min(1, Double($0.remaining(now)) / max(1, $0.end.timeIntervalSince($0.start)))
        } ?? engine.clock.fatigue
        let due = engine.nextReminder(rules)
        let running = monitor.working || rules.mode == .continuous || engine.clock.snoozedUntil != nil
        let reference = running ? now : engine.clock.date
        let seconds = session?.remaining(now) ?? due.map { max(0, Int(ceil($0.timeIntervalSince(reference)))) }
        let caption = !rules.enabled ? "rules.work" :
            session != nil ? "eye.resting" : seconds == nil ? "eye.fatigue" : "focus.next"
        let value = !rules.enabled ? EyeTime.countdown(rules.workSeconds) :
            seconds.map(EyeTime.countdown) ?? "\(engine.percent)%"
        let detail = !rules.enabled || session != nil ? tr("focus.duration", rules.duration) :
            due == nil ? tr("focus.tracking") : tr("focus.percent", engine.percent)
        return ZStack {
            Circle().fill(.black.opacity(0.18))
            Circle().stroke(.white.opacity(0.19), lineWidth: 8)
            Circle().trim(from: 0, to: progress)
                .stroke(engine.percent == 100 && session == nil ? .orange : Veil.accent,
                        style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 7) {
                Text(tr(caption)).font(.system(size: 14, weight: .medium))
                Text(value)
                    .font(.system(size: 46, weight: .light, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
                Text(detail)
                    .font(.system(size: 12)).foregroundStyle(Veil.accent)
            }.frame(width: 176)
        }.frame(width: 212, height: 212)
    }

    private var status: String {
        if !rules.enabled { return tr("eye.off") }
        if engine.currentBreak != nil { return tr("eye.resting") }
        if !rules.reminders { return tr("focus.tracking") }
        if engine.clock.pauseUntil != nil { return tr("focus.paused") }
        if engine.clock.snoozedUntil != nil { return tr("focus.delayed") }
        if rules.mode == .continuous || monitor.working { return tr("focus.active") }
        return tr(engine.percent == 0 ? "focus.pending" : "focus.idleNow")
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
        if !monitor.working && rules.mode == .smart { return tr("focus.whileIdle") }
        guard let due = engine.nextReminder(rules) else { return tr("focus.hint") }
        return tr("focus.since", MoonlightClock.digits(for: due))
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
                        ForEach([5, 15, 30, 60, 120, 360, 0], id: \.self) { interval in
                            Button(interval == 0 ? tr("eye.nextDay") : interval < 60 ?
                                   tr("time.minutes", interval) : tr("eye.hours", interval / 60)) {
                                monitor.pause(minutes: interval)
                            }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().disabled(!rules.reminders)
                }
            }
        }
    }

    private var quickSettings: some View {
        VStack(spacing: 14) {
            HStack {
                Label(tr("focus.scheme"), systemImage: "timer").fontWeight(.semibold)
                Spacer()
                Picker(tr("rules.mode"), selection: $monitor.rules.mode) {
                    Text(tr("eye.smart")).tag(EyeRules.Mode.smart)
                    Text(tr("eye.continuous")).tag(EyeRules.Mode.continuous)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 188)
            }
            HStack {
                Menu {
                    ForEach(BreakPlan.allCases, id: \.self) { plan in
                        Button(plan.title) { monitor.rules = plan.applying(to: rules) }
                    }
                    Divider()
                    Button(tr("focus.edit")) { monitor.page = .rules }
                } label: {
                    Text(tr("focus.preset", rules.workMinutes, rules.duration))
                }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Button(tr("eye.settings")) { monitor.page = .rules }
                    .buttonStyle(.plain).foregroundStyle(Veil.accent)
            }
        }.padding(17).eyeCard().disabled(engine.currentBreak != nil)
    }
}

private struct DayReport: View {
    let monitor: EyeMonitor
    @State private var selected: Date?
    @State private var loaded: EyeDay?
    @State private var hourly = true

    private var today: Date { monitor.engine.day.start }
    private var date: Date { selected ?? today }
    private var day: EyeDay {
        guard date != today else { return monitor.engine.day }
        if let loaded, loaded.start == date { return loaded }
        return EyeDay(start: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(tr("focus.day")).font(.system(size: 21, weight: .semibold))
                Spacer()
                Button { move(-1) } label: { Image(systemName: "chevron.left") }
                    .help(tr("focus.previous"))
                DatePicker(tr("history.range"), selection: Binding(
                    get: { date }, set: { selected = Calendar.current.startOfDay(for: $0) }
                ), in: ...today, displayedComponents: .date)
                .labelsHidden().fixedSize()
                Button { move(1) } label: { Image(systemName: "chevron.right") }
                    .help(tr("focus.nextDay")).disabled(date >= today)
                Button(tr("focus.today")) { selected = nil }.disabled(date == today)
            }.controlSize(.small)
            HStack(spacing: 15) {
                metric("history.usage", EyeTime.short(day.usage))
                Divider()
                metric("eye.peak", EyeTime.short(day.peak))
                Divider()
                metric("eye.rate", day.completionRate.map { "\($0)%" } ?? "—")
            }.frame(height: 48)
            HStack {
                Text(tr("focus.compliance", day.completed, day.countedBreaks))
                Spacer()
                Text(tr("focus.snoozed", day.deferred ?? 0))
                Spacer()
                Text(tr("eye.skipped", day.skipped))
            }.font(.system(size: 12)).foregroundStyle(Veil.dim)
            Divider()
            HStack {
                Text(comparison).font(.system(size: 12)).foregroundStyle(Veil.dim)
                Spacer()
                Picker(tr("history.unit"), selection: $hourly) {
                    Text(tr("focus.hourly")).tag(true)
                    Text(tr("eye.graph")).tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 222)
            }
            DayPlot(day: day, hourly: hourly)
                .id(date).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(19).eyeCard()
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

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr(title)).font(.system(size: 12)).foregroundStyle(Veil.dim)
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.74)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
