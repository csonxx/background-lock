import SwiftUI

enum WakeChoice: Int, CaseIterable {
    case cover = 0, halfHour = 30, hour = 60, twoHours = 120, fourHours = 240, eightHours = 480, untilQuit = -1

    func deadline(from start: Date) -> Date? {
        rawValue > 0 ? start.addingTimeInterval(Double(rawValue * 60)) : nil
    }

    func keepsAwake(covered: Bool) -> Bool { covered || self != .cover }

    @MainActor var label: String {
        switch self {
        case .cover: return tr("wake.cover")
        case .untilQuit: return tr("wake.quit")
        case .halfHour: return tr("eye.halfHour")
        default: return tr("eye.hours", rawValue / 60)
        }
    }
}

@MainActor
extension PasswordStatus {
    var label: String {
        switch self {
        case .checking: tr("pin.checking")
        case .missing: tr("pin.missing")
        case .legacy: tr("pin.legacy")
        case .configured: tr("pin.configured")
        case .unavailable: tr("pin.unavailable")
        }
    }

    var action: String? {
        switch self {
        case .checking: nil
        case .missing: tr("pin.action")
        case .legacy, .configured: tr("pin.change")
        case .unavailable: tr("pin.retry")
        }
    }

    var menuTitle: String {
        switch self {
        case .checking: tr("pin.name") + "…"
        case .missing: tr("pin.menu")
        case .legacy, .configured: tr("pin.changeTitle") + "…"
        case .unavailable: tr("pin.name") + " · " + tr("pin.retry")
        }
    }
}

@MainActor @Observable
final class ControlState {
    let eye: EyeMonitor
    let updates = AppUpdates()
    init(eye: EyeMonitor) { self.eye = eye }
    convenience init() { self.init(eye: EyeMonitor()) }
    var wake = WakeChoice.cover
    var wakeUntil: Date?
    var idle = false
    var compatibility = false
    var rescue = true
    var settings = CoverSettings()
    var black = false
    var accessibility = false
    var monitoring = false
    var trialResult: String?
    private(set) var passwordStatus = PasswordStatus.checking
    @ObservationIgnored private var passwordCheck: Task<Void, Never>?

    @discardableResult
    func refreshPasswordStatus(using lookup: @escaping @Sendable () -> PasswordStatus = { PasswordStore.local.status() })
        -> Task<Void, Never> {
        if let passwordCheck { return passwordCheck }
        if passwordStatus == .unavailable { passwordStatus = .checking }
        let task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { lookup() }.value
            guard !Task.isCancelled else { return }
            self?.passwordCheck = nil
            self?.passwordStatus = result
        }
        passwordCheck = task
        return task
    }

    // A completed save or load supersedes a lookup that started before it.
    func recordPasswordStatus(_ status: PasswordStatus) {
        passwordCheck?.cancel()
        passwordCheck = nil
        passwordStatus = status
    }

    var permissionLabel: String {
        if accessibility && monitoring { return tr("permissions.granted") }
        return accessibility || monitoring ? tr("permissions.partial") : tr("permissions.pending")
    }
}

enum ControlAction {
    case cover, trial, password, permissions, idle, compatibility, rescue, background, checkUpdates, quit
    case language(LanguageChoice), wake(WakeChoice), settings(CoverSettings)
}

struct ControlPanel: View {
    let state: ControlState
    let artwork: Artwork
    let perform: (ControlAction) -> Void
    @State private var showPermissions = false
    @State private var showResult = false
    @State private var showShortcut = false
    @State private var showDelay = false
    @State private var showDimming = false

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(state: state, artwork: artwork, perform: perform)
            if state.eye.page == .cover { coverPanel }
            else { EyeDashboard(monitor: state.eye, artwork: artwork) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Veil.canvas)
        .foregroundStyle(Veil.text)
        .tint(Veil.blue)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, Localization.shared.locale)
        .ignoresSafeArea()
    }

    private var coverPanel: some View {
        VStack(spacing: 0) {
            PanelHeading(title: "nav.cover") {
                Menu {
                    Button(tr("cover.lake")) { if state.black { perform(.background) } }
                    Button(tr("cover.black")) { if !state.black { perform(.background) } }
                } label: {
                    Label(tr(state.black ? "cover.black" : "cover.lake"), systemImage: state.black ? "clock" : "photo")
                }
                .menuStyle(.borderlessButton).fixedSize().tint(Veil.text)
                .padding(.horizontal, 11).frame(height: 32).insetControl().pointerHighlight()
                .help(tr("cover.style"))
            }
            VStack(spacing: 22) {
                preview
                HStack(alignment: .top, spacing: 18) {
                    access
                    behavior
                }
                HStack(spacing: 10) {
                    Label(tr("app.subtitle"), systemImage: "info.circle")
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let result = state.trialResult {
                        Button(tr("trial.result")) { showResult.toggle() }.foregroundStyle(Veil.accent)
                            .fixedSize().popover(isPresented: $showResult) {
                                Text(result).lineSpacing(5).padding(20).frame(maxWidth: 360)
                            }
                    }
                }
                .font(.system(size: 12.5)).foregroundStyle(Veil.dim)
            }
            .padding(.horizontal, 28).padding(.bottom, 22)
        }.buttonStyle(.plain)
    }

    private var access: some View {
        group("nav.access") {
            passwordRow
            divider
            Button { showPermissions.toggle() } label: {
                HStack(spacing: 6) {
                    itemTitle("hand.raised.fill", Veil.mint, tr("permissions.title"))
                    HStack(spacing: 5) {
                        let granted = state.accessibility && state.monitoring
                        Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        Text(state.permissionLabel)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(state.accessibility && state.monitoring ? Veil.mint : Veil.gold)
                    .fixedSize()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Veil.dim)
                }
                .padding(.horizontal, 16).frame(height: 60).contentShape(Rectangle()).pointerHighlight()
            }
            .popover(isPresented: $showPermissions) { permissionDetails }
            divider
            configurableRow(.rescue, showing: $showShortcut)
        }
    }

    private var passwordRow: some View {
        let status = state.passwordStatus
        let saved = status.isSet
        let color = saved ? Veil.mint : status == .checking ? Veil.dim : Veil.gold
        return Button { perform(.password) } label: {
            HStack(spacing: 11) {
                SymbolTile(symbol: "key.fill", tint: color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("pin.name")).font(.system(size: 14, weight: .medium)).lineLimit(2)
                    HStack(spacing: 4) {
                        if status != .checking {
                            Image(systemName: saved ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .accessibilityHidden(true)
                        }
                        Text(status.label).fontWeight(.medium).lineLimit(2)
                        if status == .configured {
                            ViewThatFits(in: .horizontal) {
                                Text("· " + tr("pin.guide")).foregroundStyle(Veil.dim).fixedSize()
                                Color.clear.frame(width: 0, height: 0)
                            }
                        }
                    }
                    .font(.system(size: 12)).foregroundStyle(color)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let action = status.action {
                    Text(action).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Veil.accent)
                        .padding(.horizontal, 11).frame(height: 30)
                        .insetControl(Veil.blue.opacity(0.14)).fixedSize()
                }
            }
            .padding(.horizontal, 16).frame(height: 68).contentShape(Rectangle()).pointerHighlight(radius: 15)
        }
        .disabled(status == .checking)
        .help(status == .configured ? tr("pin.guide") : status.label)
        .accessibilityLabel([tr("pin.name"), status.label, status.action].compactMap { $0 }.joined(separator: ", "))
    }

    private var behavior: some View {
        group("nav.behavior") {
            HStack(spacing: 5) {
                itemTitle("cup.and.saucer.fill", Veil.gold, tr("wake.title"))
                Menu {
                    Picker(tr("wake.title"), selection: Binding(get: { state.wake }, set: { perform(.wake($0)) })) {
                        ForEach(WakeChoice.allCases, id: \.self) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Text(state.wakeUntil.map { tr("wake.until", MoonlightClock.digits(for: $0)) }
                                ?? state.wake.label)
                }.menuStyle(.borderlessButton).fixedSize().tint(Veil.accent)
                    .padding(.horizontal, 8).frame(height: 29).insetControl().pointerHighlight()
            }.padding(.horizontal, 16).frame(height: 46)
            divider
            configurableRow(.idle, showing: $showDelay)
            divider
            configurableRow(.dim, showing: $showDimming).help(tr("dim.help"))
            divider
            Toggle(isOn: Binding(get: { state.compatibility }, set: { value in
                if value != state.compatibility { perform(.compatibility) }
            })) {
                itemTitle("square.3.layers.3d", Veil.mint, tr("cover.software"),
                          note: tr(state.compatibility ? "cover.softwareNote" : "cover.codex"))
            }
            .toggleStyle(.switch).tint(Veil.blue).controlSize(.small)
            .padding(.horizontal, 16).frame(height: 63)
            .help(tr("cover.softwareHelp"))
        }
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Color.black
            .overlay {
                if !state.black, let image = artwork.landscape {
                    // The image bleeds outside its crop and must never intercept navigation.
                    Image(nsImage: image).resizable().scaledToFill()
                        .accessibilityHidden(true).allowsHitTesting(false)
                    LinearGradient(colors: [Veil.background.opacity(0.75), Veil.background.opacity(0.28), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 0) {
                    TimelineView(.everyMinute) { context in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(context.date.formatted(.dateTime.month(.wide).day().weekday(.wide)
                                .locale(Localization.shared.locale)))
                                .font(.system(size: 16, weight: .medium)).padding(.leading, 5)
                            Text(MoonlightClock.digits(for: context.date))
                                .font(.system(size: 84, weight: .light, design: .rounded))
                                .monospacedDigit().tracking(-3)
                        }.shadow(color: .black.opacity(0.22), radius: 9, y: 3)
                    }
                    Spacer(minLength: 10)
                    HStack(spacing: 12) {
                        Button { perform(.cover) } label: {
                            Label(tr("cover.start"), systemImage: "moon.stars.fill")
                        }.buttonStyle(ActionStyle(primary: true)).frame(width: 165)
                        Button { perform(.trial) } label: {
                            Label(tr("trial.start"), systemImage: "timer")
                        }.buttonStyle(ActionStyle(primary: false)).frame(width: 148)
                            .background(.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 13))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 32).padding(.vertical, 26)
            }
            .overlay(shape.strokeBorder(.white.opacity(0.13)).allowsHitTesting(false))
    }

    private func group<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr(name)).font(.system(size: 16, weight: .semibold)).padding(.leading, 2)
            VStack(spacing: 0, content: content).frame(maxWidth: .infinity).eyeCard()
        }.frame(maxWidth: .infinity)
    }

    private var divider: some View {
        Veil.line.frame(height: 1).padding(.leading, 59).padding(.trailing, 16)
    }

    private func itemTitle(_ icon: String, _ color: Color, _ title: String, note: String? = nil) -> some View {
        HStack(spacing: 11) {
            SymbolTile(symbol: icon, tint: color)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                if let note {
                    Text(note).font(.system(size: 12)).foregroundStyle(Veil.dim).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }.multilineTextAlignment(.leading)
    }

    private func valueButton(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 13, weight: .medium))
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
        }
        .padding(.horizontal, 10).frame(height: 29)
        .foregroundStyle(Veil.accent).insetControl().pointerHighlight()
    }

    private func configurableRow(_ kind: CoverSettingsEditor.Kind, showing: Binding<Bool>) -> some View {
        let rescue = kind == .rescue
        let title = kind.title
        let settings = state.settings
        let enabled: Bool
        let choice: String
        switch kind {
        case .rescue:
            enabled = state.rescue
            choice = settings.shortcut + " · " + tr("time.seconds", settings.holdSeconds)
        case .idle:
            enabled = state.idle
            choice = tr("time.rest", settings.idleMinutes)
        case .dim:
            enabled = settings.dimming.enabled
            choice = tr("time.seconds", settings.dimming.seconds)
        }
        return HStack(spacing: 11) {
            SymbolTile(symbol: kind.icon, tint: rescue ? Veil.lilac : Veil.accent)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                    Spacer(minLength: 0)
                    Button { showing.wrappedValue = true } label: { valueButton(choice) }
                        .fixedSize().accessibilityLabel(title + " " + choice)
                        .popover(isPresented: showing) {
                            CoverSettingsEditor(kind: kind, settings: settings) { value in
                                showing.wrappedValue = false
                                if let value { perform(.settings(value)) }
                            }
                        }
                }
                if rescue {
                    Text(tr(enabled ? "cover.rescueOn" : "cover.rescueOff"))
                        .font(.system(size: 12)).foregroundStyle(Veil.dim)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle(title, isOn: Binding(get: { enabled }, set: { value in
                guard value != enabled else { return }
                if kind == .dim {
                    var next = settings
                    next.dimming.enabled = value
                    perform(.settings(next))
                } else { perform(rescue ? .rescue : .idle) }
            })).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 16).frame(height: rescue ? 78 : 48)
    }

    private var permissionDetails: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(tr("permissions.title"), systemImage: "hand.raised").font(.title3.bold())
            ForEach(["permissions.accessibility", "permissions.monitoring"], id: \.self) { key in
                let name = tr(key)
                let granted = key == "permissions.accessibility" ? state.accessibility : state.monitoring
                HStack {
                    Text(name)
                    Spacer()
                    Text(granted ? tr("permissions.granted") : tr("permissions.pending"))
                        .foregroundStyle(granted ? Veil.mint : Veil.gold)
                }
            }
            if !state.accessibility || !state.monitoring {
                Text(tr("permissions.body"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(tr("permissions.request")) {
                    showPermissions = false
                    perform(.permissions)
                }
                .buttonStyle(ActionStyle(primary: true, compact: true))
            }
        }
        .frame(width: 300).padding(22).background(Veil.surface)
    }
}

extension ControlPanel {
    func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.contentMinSize = NSSize(width: 984, height: 620)
        window.contentMaxSize = NSSize(width: 1260, height: 850)
        window.isReleasedWhenClosed = false
        window.title = tr("app.title")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.appearance = NSAppearance(named: .darkAqua)
        window.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: self)
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        return window
    }
}
