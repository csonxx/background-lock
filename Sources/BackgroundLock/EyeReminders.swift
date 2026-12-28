import SwiftUI
import UserNotifications

struct EyeRestView: View {
    static let miniSize = NSSize(width: 396, height: 284)

    let session: EyeBreak
    let rules: EyeRules
    let usage: Int
    let image: NSImage?
    var snooze: (() -> Void)? = nil
    let skip: (Int?) -> Void
    @State private var challenge = false
    @State private var incorrect = false
    @Environment(\.colorScheme) private var scheme

    private var mini: Bool { session.style == .mini }
    private var light: Bool { rules.theme == .light || (rules.theme == .system && scheme == .light) }

    var body: some View {
        ZStack {
            if let image, rules.theme == .lake || rules.theme == .photo {
                Color.black.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                LinearGradient(colors: [.black.opacity(0.44), .black.opacity(0.27), Veil.background.opacity(0.89)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                light ? Color(red: 0.93, green: 0.96, blue: 1) : Veil.background
            }
            VStack(spacing: mini ? 13 : 22) {
                Label(tr(session.reachedLimit ? "focus.limitReached" : "eye.restLabel"), systemImage: "eye")
                    .font(.system(size: mini ? 13 : 17, weight: .semibold))
                    .opacity(0.85)
                TimelineView(.periodic(from: session.start, by: 1)) { context in
                    let remaining = session.remaining(context.date)
                    let fraction = Double(remaining) / max(1, session.end.timeIntervalSince(session.start))
                    VStack(spacing: mini ? 6 : 14) {
                        Text(EyeTime.countdown(remaining))
                            .font(.system(size: mini ? 54 : 112, weight: .light, design: .rounded)).monospacedDigit()
                        let width: CGFloat = mini ? 166 : 310
                        Capsule().fill((light ? Color.black : .white).opacity(0.22))
                            .frame(width: width, height: mini ? 4 : 6)
                            .overlay(alignment: .leading) {
                                Capsule().fill(light ? Veil.blue : Veil.accent)
                                    .frame(width: width * min(1, fraction))
                            }.accessibilityHidden(true)
                    }
                }
                Text(rules.reminder)
                    .font(.system(size: mini ? 16 : 26, weight: .medium))
                    .shadow(color: .black.opacity(light ? 0 : 0.6), radius: 5)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
                if rules.showUsage {
                    Text(tr("eye.screenTime", EyeTime.short(usage)))
                        .font(.system(size: mini ? 12 : 16)).opacity(0.85)
                }
                if rules.skip != .hidden {
                    if challenge {
                        HStack {
                            Text("\(session.challenge) + 17 = ?").foregroundStyle(incorrect ? Color.orange : .primary)
                            ForEach(0..<3) { index in
                                let value = session.challenge + 17 + index - session.challenge % 3
                                Button("\(value)") {
                                    if value == session.challenge + 17 { skip(value) }
                                    else { incorrect = true }
                                }
                            }
                        }
                        .controlSize(.small)
                    } else {
                        HStack(spacing: 12) {
                            if let snooze, rules.skip == .button {
                                Button(tr("focus.later"), action: snooze)
                            }
                            Button(rules.skip == .button ? tr("eye.skip") : tr("rules.challenge")) {
                                if rules.skip == .challenge { challenge = true } else { skip(nil) }
                            }
                        }.controlSize(mini ? .regular : .large)
                    }
                }
            }
            .buttonStyle(RestButton(light: light, mini: mini))
            .foregroundStyle(light ? Color.black : Color.white)
            .padding(.horizontal, 18)
        }
        .clipShape(RoundedRectangle(cornerRadius: mini ? 20 : 0))
        .overlay {
            if mini {
                RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.16)).allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }

    private struct RestButton: ButtonStyle {
        let light: Bool
        let mini: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: mini ? 13 : 16, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, mini ? 16 : 24).frame(height: mini ? 32 : 44)
                .insetControl(light ? .black.opacity(0.08) : .white.opacity(0.14), radius: 10)
                .pointerHighlight().opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

@MainActor
final class EyeReminders: NSObject, UNUserNotificationCenterDelegate {
    private var panels: [NSPanel] = []
    private var banner: NSPanel?
    private var dismiss: Task<Void, Never>?
    private var noticeID: String?
    private let center = UNUserNotificationCenter.current()
    private var permitted = false

    override init() {
        super.init()
        center.delegate = self
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func permission(request: Bool) async -> Bool {
        if request { _ = try? await center.requestAuthorization(options: [.alert]) }
        let status = await center.notificationSettings().authorizationStatus
        permitted = status == .authorized || status == .provisional
        return permitted
    }

    func clear() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        dismiss?.cancel()
        banner?.orderOut(nil)
        banner = nil
        if let noticeID {
            center.removePendingNotificationRequests(withIdentifiers: [noticeID])
            center.removeDeliveredNotifications(withIdentifiers: [noticeID])
            self.noticeID = nil
        }
    }

    private func panel<Content: View>(_ view: Content, frame: NSRect, compact: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.hasShadow = compact
        panel.isOpaque = !compact
        panel.backgroundColor = compact ? .clear : .black
        panel.isMovableByWindowBackground = compact
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        return panel
    }

    func show(_ session: EyeBreak, rules: EyeRules, artwork: Artwork, photo: NSImage?,
              usage: Int, snooze: (() -> Void)?, skip: @escaping (Int?) -> Void) {
        clear()
        let mini = session.style == .mini
        let screens = !mini && rules.allDisplays ? NSScreen.screens : [NSScreen.main].compactMap { $0 }
        for screen in screens {
            let area = screen.visibleFrame
            let size = EyeRestView.miniSize
            let width = min(size.width, area.width)
            let frame = mini ? NSRect(x: area.midX - width / 2, y: area.maxY - size.height - 16, width: width, height: size.height)
                             : screen.frame
            let image = rules.theme == .photo ? photo : frame.width >= frame.height ? artwork.landscape : artwork.portrait
            let view = EyeRestView(session: session, rules: rules, usage: usage, image: image, snooze: snooze, skip: skip)
            panels.append(panel(view, frame: frame, compact: mini))
        }
    }

    func notice(_ text: String) {
        if permitted {
            let content = UNMutableNotificationContent()
            content.title = tr("eye.notice")
            content.body = text
            let id = UUID().uuidString
            noticeID = id
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { [weak self] error in
                guard error != nil else { return }
                Task { @MainActor in
                    if self?.noticeID == id { self?.fallback(text) }
                }
            }
        } else { fallback(text) }
    }

    private func fallback(_ text: String) {
        guard let area = NSScreen.main?.visibleFrame else { return }
        dismiss?.cancel()
        banner?.orderOut(nil)
        let view = Label(text, systemImage: "eye")
            .foregroundStyle(.white).font(.system(size: 14, weight: .medium))
            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity)
            .eyeCard()
        let frame = NSRect(x: area.maxX - 350, y: area.maxY - 100, width: 330, height: 80)
        banner = panel(view, frame: frame, compact: true)
        banner?.ignoresMouseEvents = true
        dismiss = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.banner?.orderOut(nil)
            self?.banner = nil
        }
    }
}
