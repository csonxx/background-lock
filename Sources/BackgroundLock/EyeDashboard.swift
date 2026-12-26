import SwiftUI

struct EyeDashboard: View {
    @Bindable var monitor: EyeMonitor
    let artwork: Artwork

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { monitor.page = .cover } label: {
                    Label(tr("eye.back"), systemImage: "chevron.left")
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                Spacer()
                Picker(tr("eye.title"), selection: $monitor.page) {
                    Text(tr("eye.today")).tag(EyeMonitor.Page.today)
                    Text(tr("eye.settings")).tag(EyeMonitor.Page.rules)
                    Text(tr("eye.trends")).tag(EyeMonitor.Page.history)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 312)
                Spacer()
                Toggle(tr("eye.enable"), isOn: $monitor.rules.enabled).toggleStyle(.switch).tint(.mint)
            }
            .padding(.horizontal, 28).padding(.top, 32).padding(.bottom, 17)
            Divider()
            switch monitor.page {
            case .today, .cover:
                EyeToday(monitor: monitor, artwork: artwork)
            case .rules:
                EyeSettings(monitor: monitor)
            case .history:
                EyeTrends(monitor: monitor)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LinearGradient(colors: [Color(red: 0.087, green: 0.135, blue: 0.223),
                                             Color(red: 0.05, green: 0.075, blue: 0.13)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.locale, Localization.shared.locale)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .alert(tr("eye.notice"), isPresented: Binding(get: { monitor.issue != nil },
                                           set: { if !$0 { monitor.issue = nil } })) {
            Button(tr("eye.ok")) { monitor.issue = nil }
        } message: { Text(monitor.issue ?? "") }
    }
}

extension View {
    func eyeCard() -> some View {
        self.background(.white.opacity(0.052), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.10)).allowsHitTesting(false))
    }
}

private struct EyeToday: View {
    let monitor: EyeMonitor
    let artwork: Artwork
    private var rules: EyeRules { monitor.rules }
    private var engine: EyeEngine { monitor.engine }
    private var day: EyeDay { engine.day }
    private var tint: Color { engine.percent >= 100 ? .orange : .mint }

    var body: some View {
        HStack(spacing: 22) {
            gauge.frame(width: 250)
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(tr("eye.usage")).font(.system(size: 23, weight: .semibold))
                    Spacer()
                    Text(rules.mode == .smart ? tr("eye.smart") : tr("eye.continuous")).foregroundStyle(.secondary)
                }
                HStack(spacing: 0) {
                    metric(tr("eye.total"), EyeTime.short(day.usage))
                    Divider()
                    metric(tr("eye.peak"), EyeTime.short(day.peak))
                    Divider()
                    metric(tr("eye.rate"), day.completionRate.map { "\($0)%" } ?? "—")
                }
                .frame(height: 58)
                .padding(.vertical, 12).eyeCard()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(tr("eye.graph")).fontWeight(.medium)
                        Spacer()
                        Text(comparison).font(.caption).foregroundStyle(.secondary)
                    }
                    DayCurve(day: day)
                }
                .padding(16).eyeCard()
                HStack(spacing: 8) {
                    Image(systemName: "bell").foregroundStyle(.mint)
                    Text(summary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(.secondary)
                actions
            }
        }
        .padding(26)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 7) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 19, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.72)
        }.frame(maxWidth: .infinity)
    }

    private var gauge: some View {
        ZStack {
            Color.black.overlay {
                if let image = artwork.portrait {
                    Image(nsImage: image).resizable().scaledToFill()
                }
            }.clipped()
            Color.black.opacity(0.27)
            VStack(spacing: 17) {
                ZStack {
                    Circle().stroke(.white.opacity(0.16), lineWidth: 9)
                    Circle().trim(from: 0, to: engine.clock.fatigue)
                        .stroke(tint, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 3) {
                        Text("\(engine.percent)%").font(.system(size: 42, weight: .medium, design: .rounded))
                        Text(tr("eye.fatigue")).foregroundStyle(.white.opacity(0.8))
                    }
                }
                .frame(width: 150, height: 150)
                Text(gaugeLabel).font(.system(size: 14, weight: .medium))
                Spacer()
                Text(tr("eye.completed", day.reminders, day.completed))
                Text(tr("eye.skipped", day.skipped)).font(.caption).foregroundStyle(.white.opacity(0.8))
            }
            .padding(.top, 40).padding(.bottom, 26)
        }.clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var gaugeLabel: String {
        if !rules.enabled { return tr("eye.off") }
        if engine.currentBreak != nil { return tr("eye.resting") }
        if engine.percent == 100 { return tr("eye.due") }
        return tr("eye.remaining", EyeTime.short(engine.remaining(rules)))
    }

    private var comparison: String {
        guard let yesterday = monitor.yesterday else { return tr("eye.yesterday") }
        let difference = day.usage - yesterday
        if difference == 0 { return tr("eye.same") }
        return tr(difference > 0 ? "eye.more" : "eye.less", EyeTime.short(abs(difference)))
    }

    private var summary: String {
        if !rules.enabled { return tr("eye.intro") }
        if !rules.reminders { return tr("eye.tracking") }
        if let until = engine.clock.pauseUntil {
            let key = Calendar.current.isDateInToday(until) ? "eye.until" : "eye.tomorrow"
            return tr(key, MoonlightClock.digits(for: until))
        }
        return tr("eye.schedule", rules.workMinutes, rules.duration, rules.repeatMinutes)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 12) {
            if let session = engine.currentBreak {
                TimelineView(.periodic(from: session.start, by: 1)) { context in
                    Text(tr("eye.left", EyeTime.countdown(session.remaining(context.date))))
                        .font(.system(size: 17, weight: .medium)).monospacedDigit()
                }
                Spacer()
                if rules.skip == .button { Button(tr("eye.skip")) { monitor.skip() } }
            } else {
                Button {
                    if rules.enabled { monitor.restNow() } else { monitor.rules.enabled = true }
                } label: {
                    Label(rules.enabled ? tr("eye.rest") : tr("eye.enable"), systemImage: rules.enabled ? "cup.and.saucer" : "eye")
                }
                .buttonStyle(ActionStyle(primary: true))
                if !rules.enabled {
                    Button(tr("eye.configure")) { monitor.page = .rules }
                        .buttonStyle(ActionStyle(primary: false)).frame(width: 156)
                } else if engine.clock.pauseUntil != nil {
                    Button(tr("eye.resume")) { monitor.pause(minutes: nil) }
                        .buttonStyle(ActionStyle(primary: false)).frame(width: 156)
                } else {
                    Menu(tr("eye.pause")) {
                        ForEach([30, 60, 120, 360, 0], id: \.self) { interval in
                            Button(interval == 0 ? tr("eye.nextDay") : interval == 30 ? tr("eye.halfHour") : tr("eye.hours", interval / 60)) {
                                monitor.pause(minutes: interval)
                            }
                        }
                    }.controlSize(.large).frame(width: 156).disabled(!rules.reminders)
                }
            }
        }.frame(height: 46)
    }
}

private struct DayCurve: View {
    let day: EyeDay
    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                for y in [0.0, 0.5, 1.0] {
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: size.height * y))
                    grid.addLine(to: CGPoint(x: size.width, y: size.height * y))
                    context.stroke(grid, with: .color(.white.opacity(0.14)), lineWidth: 1)
                }
                var curve = Path()
                var previous = -2
                for (key, sample) in day.minutes.sorted(by: { $0.key < $1.key }) {
                    let minute = Double(key) - day.start.timeIntervalSince1970 / 60
                    let point = CGPoint(x: size.width * minute / 1440.0,
                                        y: size.height * (1 - Double(sample.percentage) / 100))
                    if previous + 1 == key { curve.addLine(to: point) } else { curve.move(to: point) }
                    previous = key
                }
                context.stroke(curve, with: .color(.mint), lineWidth: 2)
            }
            .overlay {
                if day.minutes.isEmpty { Text(tr("eye.empty")).foregroundStyle(.secondary) }
            }
            HStack {
                ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                    Text(String(format: "%02d", hour))
                    if hour != 24 { Spacer() }
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}
