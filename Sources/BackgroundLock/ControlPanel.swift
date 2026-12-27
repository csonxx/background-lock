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

enum Veil {
    static let accent = Color(red: 0.45, green: 0.92, blue: 0.83)
    static let background = Color(red: 0.046, green: 0.087, blue: 0.123)
    static let dim = Color(red: 0.64, green: 0.72, blue: 0.77)
    static let surface = Color(red: 0.085, green: 0.139, blue: 0.179)
}

@MainActor @Observable
final class ControlState {
    let eye: EyeMonitor
    init(eye: EyeMonitor) { self.eye = eye }
    convenience init() { self.init(eye: EyeMonitor()) }
    var wake = WakeChoice.cover
    var wakeUntil: Date?
    var idle = false
    var compatibility = false
    var rescue = true
    var black = false
    var accessibility = false
    var monitoring = false
    var trialResult: String?

    var permissionLabel: String {
        if accessibility && monitoring { return tr("permissions.granted") }
        return accessibility || monitoring ? tr("permissions.partial") : tr("permissions.pending")
    }
}

enum ControlAction {
    case cover, trial, password, permissions, idle, compatibility, rescue, background, quit
    case language(LanguageChoice), wake(WakeChoice)
}

struct ControlPanel: View {
    let state: ControlState
    let artwork: Artwork
    let perform: (ControlAction) -> Void
    @State private var showHelp = false
    @State private var showPermissions = false
    @State private var showResult = false

    private let muted = Veil.dim
    private var eye: EyeMonitor { state.eye }

    var body: some View {
        VStack(spacing: 0) {
            header
            if eye.page == .cover { coverPanel }
            else { EyeDashboard(monitor: eye, artwork: artwork) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Veil.background)
        .tint(Veil.accent)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, Localization.shared.locale)
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 0) {
            if let image = artwork.icon {
                Image(nsImage: image).resizable().frame(width: 41, height: 41)
            }
            Text(tr("app.title")).font(.system(size: 19, weight: .semibold)).padding(.leading, 6)
            Spacer()
            HStack(spacing: 4) {
                tab(.cover, "moon.stars", "nav.cover")
                tab(.today, "eye", "eye.title")
                tab(.history, "chart.bar", "eye.trends")
                tab(.rules, "slider.horizontal.3", "eye.settings")
            }
            Spacer()
            utilityMenu
        }
        .padding(.horizontal, 26).padding(.top, 26).padding(.bottom, 17)
        .buttonStyle(.plain)
    }

    private func tab(_ page: EyeMonitor.Page, _ symbol: String, _ title: String) -> some View {
        let selected = eye.page == page
        return Button { eye.page = page } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14))
                Text(tr(title)).font(.system(size: 13, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? Veil.accent : muted)
            .padding(.horizontal, 14).frame(height: 34)
            .background(selected ? Veil.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var coverPanel: some View {
        VStack(spacing: 21) {
            preview
            HStack(alignment: .top, spacing: 20) {
                group("nav.access") {
                    row("key", tr("pin.name"), tr("pin.action"), color: Veil.accent) { perform(.password) }
                    divider
                    row("hand.raised", tr("permissions.title"), state.permissionLabel,
                        color: state.accessibility && state.monitoring ? Veil.accent : .orange) {
                        showPermissions.toggle()
                    }
                    .popover(isPresented: $showPermissions) { permissionDetails }
                    divider
                    setting("lifepreserver", tr("cover.rescue"), state.rescue, .rescue,
                            note: state.rescue ? tr("cover.rescueOn") : tr("cover.rescueOff"))
                }
                group("nav.behavior") {
                    HStack {
                        itemTitle("cup.and.saucer", tr("wake.title"))
                        Menu {
                            Picker(tr("wake.title"), selection: Binding(get: { state.wake }, set: { perform(.wake($0)) })) {
                                ForEach(WakeChoice.allCases, id: \.self) { choice in
                                    Text(choice.label).tag(choice)
                                }
                            }.pickerStyle(.inline)
                        } label: {
                            Text(state.wakeUntil.map { tr("wake.until", MoonlightClock.digits(for: $0)) }
                                 ?? state.wake.label)
                        }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(Veil.accent)
                    }.padding(.horizontal, 17).frame(height: 52)
                    divider
                    setting("timer", tr("cover.idle"), state.idle, .idle)
                        .help(tr("cover.session"))
                    divider
                    setting("square.3.layers.3d", tr("cover.software"), state.compatibility, .compatibility,
                            note: state.compatibility ? tr("cover.softwareNote") : tr("cover.codex"))
                        .help(tr("cover.softwareHelp"))
                }
            }
            HStack {
                Label(tr("app.subtitle"), systemImage: "info.circle")
                Spacer()
                if let result = state.trialResult {
                    Button(tr("trial.result")) { showResult.toggle() }.foregroundStyle(Veil.accent)
                        .popover(isPresented: $showResult) { Text(result).lineSpacing(5).padding(20) }
                }
                Button(tr("app.quitButton")) { perform(.quit) }.padding(.leading, 16)
            }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(muted)
        }
        .padding(.horizontal, 26).padding(.bottom, 21)
        .buttonStyle(.plain)
    }

    private var preview: some View {
        ZStack(alignment: .leading) {
            Color.black.overlay {
                if !state.black, let image = artwork.landscape {
                    // Clipping draws only the preview, but the scaled image extends over the tabs.
                    Image(nsImage: image).resizable().scaledToFill()
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }.clipped()
            if !state.black {
                LinearGradient(colors: [.black.opacity(0.62), .black.opacity(0.10), .clear],
                               startPoint: .leading, endPoint: .trailing)
            }
            VStack(alignment: .leading, spacing: 0) {
                TimelineView(.everyMinute) { context in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(context.date.formatted(.dateTime.month(.wide).day().weekday(.wide)
                            .locale(Localization.shared.locale)))
                            .font(.system(size: 16, weight: .medium)).padding(.leading, 4)
                        Text(MoonlightClock.digits(for: context.date))
                            .font(.system(size: 83, weight: .thin)).monospacedDigit().tracking(-2)
                    }.shadow(color: .black.opacity(0.25), radius: 6)
                }
                Spacer(minLength: 16)
                HStack(spacing: 12) {
                    Button { perform(.cover) } label: {
                        Label(tr("cover.start"), systemImage: "moon.stars.fill")
                    }.buttonStyle(ActionStyle(primary: true)).frame(width: 166)
                    Button { perform(.trial) } label: {
                        Label(tr("trial.start"), systemImage: "timer")
                    }.buttonStyle(ActionStyle(primary: false)).frame(width: 148)
                    Spacer()
                    Menu {
                        Button(tr("cover.lake")) { if state.black { perform(.background) } }
                        Button(tr("cover.black")) { if !state.black { perform(.background) } }
                    } label: {
                        Label(state.black ? tr("cover.black") : tr("cover.lake"), systemImage: "photo")
                    }
                    .menuStyle(.borderlessButton).fixedSize().padding(10)
                    .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    .help(tr("cover.style"))
                }
            }.padding(.horizontal, 30).padding(.vertical, 28)
        }
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(.white.opacity(0.11)))
    }

    @ViewBuilder private func group<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(tr(name)).font(.system(size: 15, weight: .semibold)).padding(.leading, 3)
            VStack(spacing: 0, content: content)
                .frame(maxWidth: .infinity).eyeCard()
        }
    }

    private var divider: some View {
        Color.white.opacity(0.10).frame(height: 1).padding(.horizontal, 16)
    }

    private func itemTitle(_ icon: String, _ title: String, note: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(muted)
                .frame(width: 21).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .medium))
                if let note {
                    Text(note).font(.system(size: 12)).foregroundStyle(muted)
                }
            }
            Spacer(minLength: 4)
        }
    }

    private func row(_ icon: String, _ title: String, _ value: String,
                     color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                itemTitle(icon, title)
                Text(value).font(.system(size: 14)).foregroundStyle(color)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
            }
            .padding(.horizontal, 17).frame(height: 52).contentShape(Rectangle())
        }
    }

    private func setting(_ icon: String, _ title: String, _ enabled: Bool,
                         _ action: ControlAction, note: String? = nil) -> some View {
        Toggle(isOn: Binding(get: { enabled }, set: { value in
            if value != enabled { perform(action) }
        })) {
            itemTitle(icon, title, note: note)
        }
        .toggleStyle(.switch)
        .tint(Veil.accent)
        .padding(.horizontal, 17)
        .frame(height: note == nil ? 52 : 70)
    }

    private var utilityMenu: some View {
        HStack(spacing: 14) {
            Button { showHelp.toggle() } label: {
                Image(systemName: "questionmark.circle").font(.system(size: 17)).accessibilityLabel(tr("help.title"))
            }
            .popover(isPresented: $showHelp) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("help.title")).font(.headline)
                    Text(tr("help.first"))
                    Text(tr("help.unlock"))
                    Text(tr("help.privacy"))
                    Text(tr("help.reopen"))
                }
                .frame(width: 290, alignment: .leading).padding(20)
            }
            Menu {
                Picker(tr("language.title"), selection: Binding(
                    get: { Localization.shared.choice },
                    set: { perform(.language($0)) }
                )) {
                    ForEach(LanguageChoice.allCases, id: \.self) { language in
                        Text(verbatim: language.name).tag(language)
                    }
                }.pickerStyle(.inline)
            } label: {
                Label(Localization.shared.active.name, systemImage: "globe")
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(muted).font(.system(size: 13))
    }

    private var permissionDetails: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("permissions.title")).font(.headline)
            ForEach(["permissions.accessibility", "permissions.monitoring"], id: \.self) { key in
                let name = tr(key)
                let granted = key == "permissions.accessibility" ? state.accessibility : state.monitoring
                HStack {
                    Text(name)
                    Spacer()
                    Text(granted ? tr("permissions.granted") : tr("permissions.pending"))
                        .foregroundStyle(granted ? Color.mint : .orange)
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
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 275).padding(20)
    }
}

struct ActionStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        let colors = primary
            ? [Veil.accent, Color(red: 0.29, green: 0.83, blue: 0.74)]
            : [Color(red: 0.15, green: 0.22, blue: 0.28), Veil.surface]
        configuration.label
            .font(.system(size: primary ? 15 : 14, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? Veil.background : .white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.18)))
            .brightness(configuration.isPressed ? -0.10 : 0)
            .contentShape(Rectangle())
    }
}

extension ControlPanel {
    func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 628),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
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
