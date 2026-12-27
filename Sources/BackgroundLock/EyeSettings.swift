import SwiftUI
import ServiceManagement

struct EyeSettings: View {
    @Bindable var monitor: EyeMonitor
    let artwork: Artwork
    @State private var preview: EyeBreak?
    @State private var login = false
    private var rules: EyeRules { monitor.rules }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(tr("eye.settings")).font(.system(size: 21, weight: .semibold))
                Spacer()
                Button {
                    let start = Date()
                    preview = EyeBreak(start: start, end: start.addingTimeInterval(Double(rules.restSeconds)),
                                       style: .mini, challenge: 36)
                } label: { Label(tr("focus.preview"), systemImage: "play.circle") }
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
                            .frame(width: 368, height: 260).padding(10)
                    }
                }
                Toggle(tr("eye.enable"), isOn: $monitor.rules.enabled).toggleStyle(.switch)
            }.padding(.horizontal, 28)
            sections
        }
    }

    private var sections: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 16) {
                    schedule
                    detection
                    daily
                }
                VStack(spacing: 16) {
                    reminders
                    appearance
                    system
                }
            }
            .padding(.horizontal, 26).padding(.vertical, 7)
        }
        .disabled(monitor.engine.currentBreak != nil)
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(.mint)
        .onAppear { login = SMAppService.mainApp.status == .enabled }
    }

    private func section<Content: View>(_ title: String, _ icon: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(title, systemImage: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.mint)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16).eyeCard()
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                .multilineTextAlignment(.trailing).frame(width: 54).textFieldStyle(.roundedBorder)
            Stepper(title, value: limited, in: bounds).labelsHidden()
            Text(unit).foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
        }
    }

    private var schedule: some View {
        section(tr("rules.schedule"), "timer") {
            number(tr("rules.work"), $monitor.rules.workMinutes, 1...240, tr("rules.minutes"))
            number(tr("rules.rest"), $monitor.rules.restSeconds, 10...3600, tr("rules.seconds"))
            number(tr("rules.repeat"), $monitor.rules.repeatMinutes, 1...120, tr("rules.minutes"))
            HStack {
                ForEach(BreakPlan.allCases, id: \.self) { plan in
                    Button(plan.title) { monitor.rules = plan.applying(to: rules) }
                }
            }
            note(tr("rules.fatigue"))
        }
    }

    private var detection: some View {
        section(tr("rules.activity"), "waveform.path.ecg") {
            Picker(tr("rules.mode"), selection: $monitor.rules.mode) {
                Text(tr("eye.smart")).tag(EyeRules.Mode.smart)
                Text(tr("eye.continuous")).tag(EyeRules.Mode.continuous)
            }.pickerStyle(.segmented).labelsHidden()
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
                note(tr("rules.smart"))
            } else {
                note(tr("rules.continuous"))
            }
            note(tr("rules.cover"))
        }
    }

    private var daily: some View {
        section(tr("rules.daily"), "sun.max") {
            toggle(tr("rules.notify"), $monitor.rules.daily)
            number(tr("rules.orange"), $monitor.rules.firstHours, 1...(rules.secondHours - 1), tr("rules.hours"))
            number(tr("rules.red"), $monitor.rules.secondHours, (rules.firstHours + 1)...24, tr("rules.hours"))
        }
    }

    private var reminders: some View {
        section(tr("rules.breaks"), "bell") {
            toggle(tr("rules.automatic"), $monitor.rules.reminders)
            Picker(tr("rules.style"), selection: $monitor.rules.style) {
                Text(tr("rules.mini")).tag(EyeRules.Style.mini)
                Text(tr("rules.full")).tag(EyeRules.Style.full)
                Text(tr("rules.notification")).tag(EyeRules.Style.notification)
            }.pickerStyle(.segmented).labelsHidden()
            if rules.style != .notification {
                if rules.style == .full { toggle(tr("rules.displays"), $monitor.rules.allDisplays) }
                toggle(tr("rules.advance"), $monitor.rules.advance)
                toggle(tr("rules.sound"), $monitor.rules.sound)
                Picker(tr("rules.skip"), selection: $monitor.rules.skip) {
                    Text(tr("rules.button")).tag(EyeRules.Skip.button)
                    Text(tr("rules.challenge")).tag(EyeRules.Skip.challenge)
                    Text(tr("rules.hidden")).tag(EyeRules.Skip.hidden)
                }
            } else {
                note(tr("rules.noCountdown"))
            }
            if rules.enabled && !monitor.notificationAllowed {
                HStack {
                    note(tr("rules.banner"))
                    Spacer()
                    Button(tr("rules.allow")) { monitor.checkNotificationPermission(request: true) }
                }
            }
        }
    }

    private var appearance: some View {
        section(tr("rules.appearance"), "photo") {
            TextField(tr("rules.message"), text: Binding(get: { rules.displayMessage }, set: {
                monitor.rules.message = String($0.prefix(48))
            })).textFieldStyle(.roundedBorder)
            toggle(tr("rules.usage"), $monitor.rules.showUsage)
            Picker(tr("rules.theme"), selection: $monitor.rules.theme) {
                Text(tr("cover.lake")).tag(EyeRules.Theme.lake)
                Text(tr("language.system")).tag(EyeRules.Theme.system)
                Text(tr("rules.light")).tag(EyeRules.Theme.light)
                Text(tr("rules.dark")).tag(EyeRules.Theme.dark)
                if monitor.photo != nil { Text(tr("rules.photo")).tag(EyeRules.Theme.photo) }
            }
            Button(tr("rules.choose")) { monitor.chooseImage() }
        }
    }

    private var system: some View {
        section(tr("rules.system"), "menubar.rectangle") {
            toggle(tr("rules.percent"), $monitor.rules.barFatigue)
            toggle(tr("rules.next"), Binding(get: { rules.barNext == true }, set: { monitor.rules.barNext = $0 }))
            toggle(tr("rules.usage"), $monitor.rules.barUsage)
            toggle(tr("rules.count"), $monitor.rules.barCount)
            toggle(tr("rules.dock"), $monitor.rules.dock)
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
            if enable && !login { monitor.issue = tr("error.login") }
        } catch { monitor.issue = tr("error.loginUpdate") }
    }
}
