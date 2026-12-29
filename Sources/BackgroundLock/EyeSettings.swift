import SwiftUI
import ServiceManagement

struct EyeSettings: View {
    @Bindable var monitor: EyeMonitor
    let artwork: Artwork
    @State private var preview: EyeBreak?
    @State private var login = false
    private var rules: EyeRules { monitor.rules }

    var body: some View {
        VStack(spacing: 0) {
            PanelHeading(title: "eye.settings") {
                Button {
                    let start = Date()
                    preview = EyeBreak(start: start, end: start.addingTimeInterval(Double(rules.restSeconds)),
                                       style: .mini, challenge: 36)
                } label: { Label(tr("focus.preview"), systemImage: "play.circle") }
                .buttonStyle(ActionStyle(primary: false, compact: true))
                .disabled(monitor.engine.currentBreak != nil)
                .popover(item: $preview) { session in
                    if rules.style == .notification {
                        VStack(alignment: .leading, spacing: 9) {
                            Label(tr("eye.notice"), systemImage: "eye").font(.headline)
                            Text(rules.reminder + " · " + rules.duration)
                        }.padding(20).frame(width: 310)
                    } else {
                        EyeRestView(session: session, rules: rules, usage: monitor.engine.day.usage,
                                    image: rules.theme == .photo ? monitor.photo : artwork.landscape,
                                    snooze: rules.skip == .button && rules.reminders ? { preview = nil } : nil,
                                    skip: { _ in preview = nil })
                            .frame(width: EyeRestView.miniSize.width, height: EyeRestView.miniSize.height).padding(10)
                    }
                }
                Toggle(tr("eye.enable"), isOn: $monitor.rules.enabled).toggleStyle(.switch)
                    .font(.system(size: 13, weight: .medium))
            }
            sections
        }
    }

    private var sections: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 18) {
                    schedule
                    detection
                    daily
                }
                VStack(spacing: 18) {
                    reminders
                    appearance
                    system
                }
            }
            .padding(.horizontal, 28).padding(.bottom, 24)
        }
        .disabled(monitor.engine.currentBreak != nil)
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.system(size: 14))
        .onAppear { login = SMAppService.mainApp.status == .enabled }
    }

    private func section<Content: View>(_ title: String, _ icon: String, _ tint: Color,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                SymbolTile(symbol: icon, tint: tint)
                Text(title).font(.system(size: 16, weight: .semibold))
            }.padding(.bottom, 2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(19).eyeCard()
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).lineSpacing(3).foregroundStyle(Veil.dim).fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        HStack { Text(title); Spacer(); Toggle(title, isOn: value).labelsHidden() }
    }

    private func number(_ title: String, _ value: Binding<Int>, _ bounds: ClosedRange<Int>, _ unit: String) -> some View {
        let limited = Binding(get: { value.wrappedValue },
                              set: { value.wrappedValue = min(bounds.upperBound, max(bounds.lowerBound, $0)) })
        return HStack {
            Text(title)
            Spacer()
            TextField(title, value: limited, format: .number.grouping(.never))
                .textFieldStyle(.plain).multilineTextAlignment(.center)
                .font(.system(size: 14, weight: .medium, design: .rounded)).monospacedDigit()
                .frame(width: 56, height: 29).insetControl(.black.opacity(0.21))
            Stepper(title, value: limited, in: bounds).labelsHidden()
            Text(unit).font(.system(size: 12)).foregroundStyle(Veil.dim).frame(width: 33, alignment: .leading)
        }
    }

    private var schedule: some View {
        section(tr("rules.schedule"), "timer", Veil.accent) {
            number(tr("rules.work"), $monitor.rules.workMinutes, 1...240, tr("rules.minutes"))
            number(tr("rules.rest"), $monitor.rules.restSeconds, 10...3600, tr("rules.seconds"))
            if !rules.fixed {
                number(tr("rules.repeat"), $monitor.rules.repeatMinutes, 1...120, tr("rules.minutes"))
            }
            HStack {
                ForEach(BreakPlan.allCases, id: \.self) { plan in
                    let preset = plan.applying(to: rules)
                    let selected = preset == rules
                    Button { monitor.rules = plan.applying(to: rules) } label: {
                        Text(plan.title).font(.system(size: 12, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(selected ? Veil.accent : Veil.dim)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .insetControl(selected ? Veil.blue.opacity(0.17) : .white.opacity(0.045))
                            .pointerHighlight()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if !rules.fixed {
                Divider()
                toggle(tr("rules.limit"), Binding(get: { rules.usesLimit }, set: { monitor.rules.limitEnabled = $0 }))
                if rules.usesLimit {
                    number(tr("rules.limitAfter"), Binding(get: { rules.maximumMinutes }, set: {
                        monitor.rules.limitMinutes = $0
                    }), 1...1440, tr("rules.minutes"))
                    note(tr("rules.limitHint"))
                }
            }
        }
    }

    private var detection: some View {
        section(tr("rules.activity"), "waveform.path.ecg", Veil.mint) {
            Segments(title: "rules.mode", selection: $monitor.rules.mode,
                     choices: EyeRules.Mode.choices)
            if rules.mode == .smart {
                toggle(tr("rules.pointer"), $monitor.rules.pointer)
                toggle(tr("rules.keyboard"), $monitor.rules.keyboard)
                toggle(tr("rules.changes"), Binding(get: { rules.screenChanges }, set: { monitor.toggleVisualActivity($0) }))
                if monitor.visualUnavailable { note(tr("rules.noCapture")) }
                if !rules.pointer && !rules.keyboard && !rules.screenChanges {
                    Text(tr("rules.noSignals")).foregroundStyle(.orange)
                }
                number(tr("focus.idle"), Binding(get: { rules.idleGrace }, set: {
                    monitor.rules.idleSeconds = $0
                }), 5...180, tr("rules.seconds"))
                number(tr("rules.fasterIdle"), Binding(get: { rules.fasterAfter }, set: {
                    monitor.rules.fasterIdleSeconds = $0
                }), rules.fasterRange, tr("rules.seconds"))
                number(tr("rules.fullIdle"), Binding(get: { rules.idleReset }, set: {
                    monitor.rules.fullIdleSeconds = $0
                }), rules.idleResetRange, tr("rules.seconds"))
                note(tr("rules.fatigue"))
                note(tr("rules.smart"))
            } else {
                note(tr(rules.fixed ? "rules.fixed" : "rules.continuous"))
            }
            note(tr("rules.cover"))
        }
    }

    private var daily: some View {
        section(tr("rules.daily"), "sun.max", Veil.gold) {
            toggle(tr("rules.notify"), $monitor.rules.daily)
            number(tr("rules.orange"), $monitor.rules.firstHours, 1...(rules.secondHours - 1), tr("rules.hours"))
            number(tr("rules.red"), $monitor.rules.secondHours, (rules.firstHours + 1)...24, tr("rules.hours"))
        }
    }

    private var reminders: some View {
        section(tr("rules.breaks"), "bell", Veil.gold) {
            toggle(tr("rules.automatic"), $monitor.rules.reminders)
            Segments(title: "rules.style", selection: $monitor.rules.style,
                     choices: [("rules.mini", .mini), ("rules.full", .full), ("rules.notification", .notification)])
            if rules.style != .notification {
                if rules.style == .full { toggle(tr("rules.displays"), $monitor.rules.allDisplays) }
                toggle(tr("rules.advance"), $monitor.rules.advance)
                toggle(tr("rules.sound"), $monitor.rules.sound)
                Picker(tr("rules.skip"), selection: $monitor.rules.skip) {
                    Text(tr("rules.button")).tag(EyeRules.Skip.button)
                    Text(tr("rules.challenge")).tag(EyeRules.Skip.challenge)
                    Text(tr("rules.hidden")).tag(EyeRules.Skip.hidden)
                }.pickerStyle(.menu).buttonStyle(.borderless).tint(Veil.accent)
            } else {
                note(tr(rules.fixed ? "rules.fixedNotification" : "rules.noCountdown"))
            }
            if rules.enabled && !monitor.notificationAllowed {
                HStack {
                    note(tr("rules.banner"))
                    Spacer()
                    Button(tr("rules.allow")) { monitor.checkNotificationPermission(request: true) }
                        .buttonStyle(ActionStyle(primary: false, compact: true)).fixedSize()
                }
            }
        }
    }

    private var appearance: some View {
        section(tr("rules.appearance"), "photo", Veil.lilac) {
            TextField(tr("rules.message"), text: Binding(get: { rules.displayMessage }, set: {
                monitor.rules.message = String($0.prefix(48))
            })).textFieldStyle(.plain).padding(.horizontal, 11).frame(height: 34)
                .insetControl(.black.opacity(0.21))
            toggle(tr("rules.usage"), $monitor.rules.showUsage)
            Picker(tr("rules.theme"), selection: $monitor.rules.theme) {
                Text(tr("cover.lake")).tag(EyeRules.Theme.lake)
                Text(tr("language.system")).tag(EyeRules.Theme.system)
                Text(tr("rules.light")).tag(EyeRules.Theme.light)
                Text(tr("rules.dark")).tag(EyeRules.Theme.dark)
                if monitor.photo != nil { Text(tr("rules.photo")).tag(EyeRules.Theme.photo) }
            }.pickerStyle(.menu).buttonStyle(.borderless).tint(Veil.accent)
            Button { monitor.chooseImage() } label: {
                Label(tr("rules.choose"), systemImage: "photo.badge.plus")
            }.buttonStyle(ActionStyle(primary: false, compact: true))
        }
    }

    private var system: some View {
        section(tr("rules.system"), "menubar.rectangle", Veil.accent) {
            if !rules.fixed { toggle(tr("rules.percent"), $monitor.rules.barFatigue) }
            toggle(tr("rules.next"), Binding(get: { rules.showsNext }, set: { monitor.rules.barNext = $0 }))
            toggle(tr("rules.usage"), $monitor.rules.barUsage)
            toggle(tr("rules.count"), $monitor.rules.barCount)
            if !rules.fixed { toggle(tr("rules.dock"), $monitor.rules.dock) }
            toggle(tr("rules.keys"), $monitor.rules.shortcuts)
            if rules.shortcuts {
                note(tr("rules.keyHelp"))
            }
            toggle(tr("rules.login"), Binding(get: { login }, set: { changeLogin($0) }))
        }
    }

    private func changeLogin(_ enable: Bool) {
        do {
            if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            login = SMAppService.mainApp.status == .enabled
            if enable && !login { monitor.issue = EyeMonitor.Issue(key: "error.login") }
        } catch { monitor.issue = EyeMonitor.Issue(key: "error.loginUpdate") }
    }
}
