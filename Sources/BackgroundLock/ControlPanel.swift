import SwiftUI

@MainActor @Observable
final class ControlState {
    let eye = EyeMonitor()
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
    case language(LanguageChoice)
}

struct ControlPanel: View {
    let state: ControlState
    let artwork: Artwork
    let perform: (ControlAction) -> Void

    @State private var showHelp = false
    @State private var showPermissions = false
    @State private var showResult = false

    private let blue = Color(red: 0.48, green: 0.76, blue: 1)
    private let muted = Color(red: 0.72, green: 0.77, blue: 0.86)

    var body: some View {
        if state.eye.page == .cover {
            coverPanel
        } else {
            EyeDashboard(monitor: state.eye, artwork: artwork)
        }
    }

    private var coverPanel: some View {
        HStack(spacing: 0) {
            preview.frame(width: 310)
                .overlay(alignment: .topTrailing) {
                    Button { state.eye.page = .today } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "eye")
                            Text(state.eye.rules.enabled ? tr("eye.percent", state.eye.engine.percent) : tr("eye.title"))
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(.white).font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.white.opacity(0.13), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.2)))
                    }
                    .padding(.trailing, 18).padding(.top, 26)
                }
            VStack(spacing: 0) {
                header
                actions.padding(.vertical, 22)
                group {
                    row("lock", tr("pin.name"), tr("pin.action"), color: blue) { perform(.password) }
                    divider
                    row("hand.raised", tr("permissions.title"), state.permissionLabel,
                        color: state.accessibility && state.monitoring ? .mint : .orange) {
                        showPermissions.toggle()
                    }
                    .popover(isPresented: $showPermissions) { permissionDetails }
                }
                .padding(.bottom, 15)
                group {
                    setting("clock", tr("cover.idle"), state.idle, .idle)
                        .help(tr("cover.session"))
                    divider
                    setting("square.3.layers.3d", tr("cover.software"), state.compatibility, .compatibility,
                            note: state.compatibility ? tr("cover.softwareNote") : nil)
                        .help(tr("cover.softwareHelp"))
                    divider
                    setting("exclamationmark.triangle", tr("cover.rescue"), state.rescue, .rescue,
                            note: state.rescue ? tr("cover.rescueOn") : tr("cover.rescueOff"))
                }
                Spacer(minLength: 16)
                footer
            }
            .padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 25)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [
                Color(red: 0.095, green: 0.134, blue: 0.217),
                Color(red: 0.06, green: 0.09, blue: 0.153)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private var preview: some View {
        TimelineView(.everyMinute) { context in
            MoonlightClock(date: context.date, artwork: artwork, black: state.black, preview: true)
        }
        .overlay(alignment: .bottom) {
            Menu {
                Button { if state.black { perform(.background) } } label: {
                    Label(tr("cover.lake"), systemImage: state.black ? "moon.stars" : "checkmark")
                }
                Button { if !state.black { perform(.background) } } label: {
                    Label(tr("cover.black"), systemImage: state.black ? "checkmark" : "circle.fill")
                }
            } label: {
                Label(state.black ? tr("cover.black") : tr("cover.lake"),
                      systemImage: state.black ? "circle.lefthalf.filled" : "moon.stars")
            }
            .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 7)
            .background(.white.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.2)).allowsHitTesting(false))
            .help(tr("cover.style"))
            .padding(.bottom, 27)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                if let icon = artwork.icon {
                    Image(nsImage: icon).resizable().frame(width: 48, height: 48)
                        .padding(.leading, -4).accessibilityHidden(true)
                }
                Text(tr("app.title")).font(.system(size: 25, weight: .semibold))
                Spacer()
                HStack(spacing: 7) {
                    Circle().fill(state.idle ? .mint : muted.opacity(0.65)).frame(width: 8, height: 8)
                    Text(state.idle ? tr("app.idle") : tr("app.ready"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
                }
            }
            Text(tr("app.subtitle"))
                .foregroundStyle(muted).font(.system(size: 14))
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { perform(.cover) } label: {
                Label(tr("cover.start"), systemImage: "lock.fill")
            }
            .buttonStyle(ActionStyle(primary: true))
            Button { perform(.trial) } label: {
                Label(tr("trial.start"), systemImage: "timer")
            }
            .buttonStyle(ActionStyle(primary: false))
            .frame(width: 164)
        }
        .labelStyle(.titleAndIcon)
    }

    private func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(.white.opacity(0.056), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.11)).allowsHitTesting(false))
    }

    private var divider: some View {
        Color.white.opacity(0.10).frame(height: 1).padding(.horizontal, 16)
    }

    private func itemTitle(_ icon: String, _ title: String, note: String? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(muted)
                .frame(width: 21).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15))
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
            .padding(.horizontal, 17).frame(height: 48).contentShape(Rectangle())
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
        .tint(.blue)
        .padding(.horizontal, 17)
        .frame(height: note == nil ? 48 : 64)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { showHelp.toggle() } label: {
                Label(tr("help.title"), systemImage: "questionmark.circle")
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
            if let result = state.trialResult {
                Button { showResult.toggle() } label: {
                    Label(tr("trial.result"), systemImage: "list.bullet.clipboard")
                }
                .popover(isPresented: $showResult) {
                    Text(result).lineSpacing(5).padding(20)
                }
            }
            Spacer(minLength: 0)
            Menu {
                Picker(tr("language.title"), selection: Binding(
                    get: { Localization.shared.choice },
                    set: { perform(.language($0)) }
                )) {
                    Text(tr("language.system")).tag(LanguageChoice.system)
                    Text(verbatim: "简体中文").tag(LanguageChoice.chinese)
                    Text(verbatim: "English").tag(LanguageChoice.english)
                }.pickerStyle(.inline)
            } label: {
                Label(Localization.shared.isChinese ? "中文" : "English", systemImage: "globe")
            }
            .menuStyle(.borderlessButton).fixedSize()
            Button(tr("app.quitButton")) { perform(.quit) }.foregroundStyle(muted)
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(blue).font(.system(size: 13))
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
            Text(tr("permissions.body"))
                .foregroundStyle(.secondary)
            if !state.accessibility || !state.monitoring {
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
            ? [Color(red: 0.20, green: 0.55, blue: 1), Color(red: 0.02, green: 0.36, blue: 0.97)]
            : [Color.white.opacity(0.12), Color.white.opacity(0.065)]
        configuration.label
            .font(.system(size: primary ? 17 : 15, weight: primary ? .semibold : .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 46)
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
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 554),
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
