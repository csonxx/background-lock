import SwiftUI

struct Sidebar: View {
    let state: ControlState
    let artwork: Artwork
    let perform: (ControlAction) -> Void
    @State private var showHelp = false
    @State private var showUpdates = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                if let icon = artwork.icon {
                    Image(nsImage: icon).resizable().frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                }
                Text(tr("app.title")).font(.system(size: 20, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.9)
            }
            .padding(.leading, 6).padding(.top, 39).padding(.bottom, 29)
            VStack(spacing: 5) {
                tab(.cover, "moon.stars", "nav.cover")
                tab(.today, "eye", "eye.title")
                tab(.history, "chart.bar", "eye.trends")
                tab(.rules, "slider.horizontal.3", "eye.settings")
            }
            Spacer(minLength: 16)
            if state.eye.rules.enabled && state.eye.rules.showUsage {
                usage
            }
            Divider().padding(.horizontal, 9).padding(.vertical, 14)
            utilities
        }
        .padding(.horizontal, 14).padding(.bottom, 16)
        .frame(width: 190)
        .background {
            LinearGradient(colors: [Color(red: 0.115, green: 0.144, blue: 0.22), Veil.sidebar, Veil.background],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .overlay(alignment: .trailing) { Veil.line.frame(width: 1).allowsHitTesting(false) }
        .buttonStyle(.plain)
    }

    private func tab(_ page: EyeMonitor.Page, _ symbol: String, _ key: String) -> some View {
        let selected = state.eye.page == page
        return Button { state.eye.page = page } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 16, weight: .medium)).frame(width: 21)
                Text(tr(key)).font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.84)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13).frame(height: 44)
            .foregroundStyle(selected ? Veil.accent : Veil.dim)
            .background(selected ? Veil.blue.opacity(0.17) : .clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .pointerHighlight(radius: 12)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var usage: some View {
        let day = state.eye.engine.day
        return Button { state.eye.page = .today } label: {
            VStack(alignment: .leading, spacing: 7) {
                Text(tr("history.usage")).font(.system(size: 12, weight: .medium)).foregroundStyle(Veil.dim)
                Text(EyeTime.short(day.usage))
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(day.hours(), id: \.date) { sample in
                        Capsule().fill(sample.use > 0 ? Veil.accent.opacity(0.84) : .white.opacity(0.16))
                            .frame(height: max(3, 29 * CGFloat(sample.use) / 3600))
                    }
                }.frame(height: 29, alignment: .bottom).accessibilityHidden(true)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).pointerHighlight()
        }
        .help(tr("focus.day"))
    }

    private var utilities: some View {
        VStack(spacing: 3) {
            Menu {
                Picker(tr("language.title"), selection: Binding(
                    get: { Localization.shared.choice }, set: { perform(.language($0)) }
                )) {
                    ForEach(LanguageChoice.allCases, id: \.self) { language in
                        Text(verbatim: language.name).tag(language)
                    }
                }.pickerStyle(.inline)
            } label: {
                Label(Localization.shared.active.name, systemImage: "globe")
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 12).frame(height: 36).pointerHighlight()
            .tint(Veil.dim).help(tr("language.title"))
            Button { showUpdates.toggle() } label: {
                utility("arrow.triangle.2.circlepath", tr("update.title"))
                    .overlay(alignment: .trailing) {
                        if state.updates.failure?.requiresRelaunch == true {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Veil.gold).font(.caption).padding(.trailing, 5)
                        } else if state.updates.pending {
                            Circle().fill(Veil.accent).frame(width: 7, height: 7).padding(.trailing, 5)
                        }
                    }
            }
            .popover(isPresented: $showUpdates) {
                UpdateSettings(updates: state.updates) {
                    showUpdates = false
                    perform(.checkUpdates)
                }
            }
            Button { showHelp.toggle() } label: { utility("questionmark.circle", tr("help.title")) }
                .popover(isPresented: $showHelp) {
                    VStack(alignment: .leading, spacing: 15) {
                        Label(tr("help.title"), systemImage: "questionmark.circle").font(.title3.bold())
                        ForEach(["help.first", "help.unlock", "help.privacy", "help.reopen"], id: \.self) { key in
                            Text(tr(key)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.system(size: 14)).lineSpacing(3)
                    .frame(width: 312, alignment: .leading).padding(22).background(Veil.surface)
                }
            Button { perform(.quit) } label: { utility("power", tr("app.quitButton")) }
        }
    }

    private func utility(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15)).frame(width: 21)
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.86)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Veil.dim)
        .padding(.horizontal, 13).frame(height: 33)
        .contentShape(Rectangle()).pointerHighlight()
    }
}
