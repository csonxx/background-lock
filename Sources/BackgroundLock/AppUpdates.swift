import Darwin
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

enum UpdateFailure: Equatable {
    case translocated, readOnly
    case other(domain: String, code: Int)

    var requiresRelaunch: Bool { self == .translocated || self == .readOnly }

    // Match Sparkle's check on the running bundle. Another copy in Applications
    // has no bearing on the volume this process is actually running from.
    static func preflight(_ url: URL) -> Self? {
        var volume = statfs()
        let readOnly = url.withUnsafeFileSystemRepresentation { path in
            guard let path, statfs(path, &volume) == 0 else { return false }
            return volume.f_flags & UInt32(MNT_RDONLY) != 0
        }
        return location(url, readOnly: readOnly)
    }

    static func location(_ url: URL, readOnly: Bool) -> Self? {
        guard readOnly else { return nil }
        return url.path.contains("/AppTranslocation/") ? .translocated : .readOnly
    }

    static func classify(_ error: NSError?) -> Self? {
        guard let error else { return nil }
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, NSUserCancelledError), (NSURLErrorDomain, NSURLErrorCancelled),
             (SUSparkleErrorDomain, Int(SUError.noUpdateError.rawValue)),
             (SUSparkleErrorDomain, Int(SUError.installationCanceledError.rawValue)),
             (SUSparkleErrorDomain, Int(SUError.installationAuthorizeLaterError.rawValue)):
            return nil
        case (SUSparkleErrorDomain, Int(SUError.runningTranslocated.rawValue)):
            return .translocated
        case (SUSparkleErrorDomain, Int(SUError.runningFromDiskImageError.rawValue)):
            return .readOnly
        default:
            return .other(domain: error.domain, code: error.code)
        }
    }

    static func installedCopy(in directories: [URL] = FileManager.default.urls(
        for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])) -> URL? {
        for directory in directories {
            let candidate = directory.appendingPathComponent("Moonveil.app", isDirectory: true)
            if Bundle(url: candidate)?.bundleIdentifier == "local.backgroundlock",
               preflight(candidate) == nil {
                return candidate
            }
        }
        return nil
    }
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
    private(set) var failure: UpdateFailure?
    private(set) var ready = false
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"

    // Only an installed app starts Sparkle. Rendering the UI in tests never starts a check.
    func start(blocked: @escaping () -> Bool) {
        guard updater == nil, Bundle.main.bundleIdentifier == "local.backgroundlock",
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return }
        // Do not schedule doomed background checks or change the user's update preferences.
        failure = UpdateFailure.preflight(Bundle.main.bundleURL)
        guard failure == nil else { return }
        self.blocked = blocked
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: self)
        let service = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        do {
            try service.start()
            updater = service
            enabled = true
            refresh()
        } catch {
            failure = UpdateFailure.classify(error as NSError)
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

    var canCheck: Bool { failure?.requiresRelaunch != true && updater?.canCheckForUpdates == true && !blocked() }

    func check() {
        guard canCheck, let updater else { return }
        failure = nil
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
        failure = nil
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        let item = (error as NSError).userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem
        latest = item?.displayVersionString ?? version
        pending = false
        failure = nil
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        latest = item.displayVersionString
        ready = true
        return false // Keep Sparkle's normal scheduler and install-on-quit behavior.
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        refresh()
        failure = UpdateFailure.classify(error as NSError?)
        if failure != nil {
            ready = false
            pending = false
        }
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
            if let failure = updates.failure, failure.requiresRelaunch {
                UpdateLocationHelp(translocated: failure == .translocated, running: Bundle.main.bundleURL,
                                   installed: UpdateFailure.installedCopy())
            } else {
                Picker(tr("update.title"), selection: Binding(get: { updates.mode }, set: { updates.choose($0) })) {
                    ForEach(UpdateMode.allCases, id: \.self) { option in
                        Text(tr("update." + option.rawValue)).tag(option)
                    }
                }
                .labelsHidden().pickerStyle(.radioGroup).disabled(!updates.enabled)
                if case .other(let domain, let code) = updates.failure {
                    Text(tr("update.failed") + " (\(domain) \(code))")
                        .font(.system(size: 12)).foregroundStyle(Veil.gold).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(tr(!updates.enabled ? "update.unavailable" :
                            updates.mode == .automatic ? "update.safe" :
                            updates.mode == .notify ? "update.hourly" : "update.off"))
                        .font(.system(size: 12)).foregroundStyle(Veil.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Link(tr("update.releases"), destination: AppUpdates.releases)
                    Spacer()
                    Button(tr("update.check"), action: check)
                        .buttonStyle(.borderedProminent).disabled(!updates.enabled)
                }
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

struct UpdateLocationHelp: View {
    let translocated: Bool
    let running: URL
    let installed: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(tr(translocated ? "update.translocated" : "update.readOnly"),
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(Veil.gold).font(.system(size: 13, weight: .semibold))
            Text(verbatim: (running.path as NSString).abbreviatingWithTildeInPath)
                .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                .foregroundStyle(Veil.dim)
            Text(tr(installed == nil ? "update.moveFirst" : "update.reopenInstalled"))
                .font(.system(size: 13)).lineSpacing(2)
            HStack {
                Link(tr("update.releases"), destination: AppUpdates.releases)
                if let installed {
                    Spacer(minLength: 6)
                    Button(tr("update.reveal")) {
                        NSWorkspace.shared.activateFileViewerSelecting([installed])
                    }.buttonStyle(.borderedProminent)
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}
