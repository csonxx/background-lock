import SwiftUI
import Sparkle

enum UpdateMode: String, CaseIterable {
    case automatic, notify, manual

    init(checks: Bool, downloads: Bool) {
        self = checks ? (downloads ? .automatic : .notify) : .manual
    }

    var checks: Bool { self != .manual }
    var downloads: Bool { self == .automatic }
}

@MainActor @Observable
final class AppUpdates: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    static let releases = URL(string: "https://github.com/csonxx/background-lock/releases/latest")!
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var blocked: () -> Bool = { true }
    private(set) var mode = UpdateMode.automatic
    private(set) var latest: String?
    private(set) var lastCheck: Date?
    private(set) var enabled = false
    private(set) var pending = false
    private(set) var failed = false
    private(set) var ready = false
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"

    // Only an installed app starts Sparkle. Rendering the UI in tests never starts a check.
    func start(blocked: @escaping () -> Bool) {
        guard updater == nil, Bundle.main.bundleIdentifier == "local.backgroundlock",
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return }
        self.blocked = blocked
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: self)
        let service = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        do {
            try service.start()
            updater = service
            enabled = true
            refresh()
        } catch {
            failed = true
        }
    }

    func refresh() {
        guard let updater else { return }
        mode = UpdateMode(checks: updater.automaticallyChecksForUpdates,
                          downloads: updater.automaticallyDownloadsUpdates)
        lastCheck = updater.lastUpdateCheckDate
    }

    func choose(_ selection: UpdateMode) {
        guard let updater else { return }
        // Sparkle owns these preferences. Only user actions change them.
        if !selection.downloads { updater.automaticallyDownloadsUpdates = false }
        updater.automaticallyChecksForUpdates = selection.checks
        if selection.downloads { updater.automaticallyDownloadsUpdates = true }
        refresh()
    }

    var canCheck: Bool { updater?.canCheckForUpdates == true && !blocked() }

    func check() {
        guard canCheck, let updater else { return }
        failed = false
        updater.checkForUpdates()
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if blocked() { throw CocoaError(.userCancelled) }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate update: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        if blocked() { throw CocoaError(.userCancelled) }
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { !blocked() }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        latest = item.displayVersionString
        failed = false
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let item = (error as NSError).userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem
        latest = item?.displayVersionString ?? version
        pending = false
        failed = false
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        latest = item.displayVersionString
        ready = true
        return false // Keep Sparkle's normal scheduler and install-on-quit behavior.
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        refresh()
        guard let error = error as NSError? else { return }
        if error.domain == SUSparkleErrorDomain && error.code == Int(SUError.noUpdateError.rawValue) { return }
        if error.domain != NSCocoaErrorDomain || error.code != NSUserCancelledError { failed = true }
    }

    // Never steal focus from automation. A scheduled update gets a badge, a user
    // check opens Sparkle's standard UI. Silent installs are left to normal quit.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                             andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                  state: SPUUserUpdateState) {
        pending = !handleShowingUpdate
    }

    func standardUserDriverWillFinishUpdateSession() {
        pending = false
        refresh()
    }
}

struct UpdateSettings: View {
    let updates: AppUpdates
    let check: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(tr("update.title"), systemImage: "arrow.triangle.2.circlepath")
                .font(.system(size: 16, weight: .semibold))
            LabeledContent(tr("update.installed"), value: updates.version)
            if let latest = updates.latest {
                LabeledContent(tr("update.latest"), value: latest)
            }
            if updates.ready {
                Text(tr("update.ready")).foregroundStyle(Veil.accent)
            }
            if let date = updates.lastCheck {
                LabeledContent(tr("update.last")) { Text(date, format: .dateTime.month().day().hour().minute()) }
            }
            Divider()
            Picker(tr("update.title"), selection: Binding(get: { updates.mode }, set: { updates.choose($0) })) {
                ForEach(UpdateMode.allCases, id: \.self) { option in
                    Text(tr("update." + option.rawValue)).tag(option)
                }
            }
            .labelsHidden().pickerStyle(.radioGroup).disabled(!updates.enabled)
            Text(tr(!updates.enabled ? "update.unavailable" : updates.failed ? "update.failed" :
                        updates.mode == .automatic ? "update.safe" :
                        updates.mode == .notify ? "update.hourly" : "update.off"))
                .font(.system(size: 12)).foregroundStyle(Veil.dim)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Link(tr("update.releases"), destination: AppUpdates.releases)
                Spacer()
                Button(tr("update.check"), action: check)
                    .buttonStyle(.borderedProminent).disabled(!updates.enabled)
            }
        }
        .frame(width: 352, alignment: .leading).padding(18)
        .background(Veil.surface)
        .foregroundStyle(.primary)
        .environment(\.locale, Localization.shared.locale)
        .environment(\.colorScheme, .dark)
        .onAppear { updates.refresh() }
    }
}
