import Carbon.HIToolbox
import CoreGraphics
import Darwin
import Foundation

struct CoverSettings: Codable, Equatable, Sendable {
    struct Dimming: Codable, Equatable, Sendable {
        static let secondsRange = 5...3600
        var enabled = false
        var seconds = 30
        var interval: TimeInterval? { enabled ? TimeInterval(seconds) : nil }
    }

    // Optional on disk so upgrading preserves existing idle and emergency settings.
    private var smartDim: Dimming?
    var dimming: Dimming {
        get { smartDim ?? Dimming() }
        set { smartDim = newValue }
    }

    static let minuteRange = 1...1440
    static let holdRange = 3...30
    static let modifiers: [(flag: CGEventFlags, symbol: String)] = [
        (.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")
    ]
    static let modifierMask = modifiers.reduce(CGEventFlags()) { $0.union($1.flag) }
    // Use the same physical positions as password entry, independent of the input method.
    static let keys: [(code: CGKeyCode, symbol: String)] = {
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E,
                       kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J,
                       kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O,
                       kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T,
                       kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                      kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        let special = [kVK_Escape, kVK_Space, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]
        return zip(letters + digits + special, "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789⎋␣←→↑↓")
            .map { (CGKeyCode($0.0), String($0.1)) }
    }()

    var idleMinutes = 5
    var holdSeconds = 8
    var modifierBits = modifierMask.rawValue
    var key: CGKeyCode?
    var flags: CGEventFlags {
        get { CGEventFlags(rawValue: modifierBits) }
        set { modifierBits = newValue.rawValue }
    }

    var isValid: Bool {
        guard Dimming.secondsRange.contains(dimming.seconds),
              Self.minuteRange.contains(idleMinutes), Self.holdRange.contains(holdSeconds),
              flags.isSubset(of: Self.modifierMask), !flags.isEmpty else { return false }
        if let key { return Self.keys.contains { $0.code == key } }
        return modifierBits.nonzeroBitCount >= 2
    }

    var shortcut: String {
        let prefix = Self.modifiers.filter { flags.contains($0.flag) }.map(\.symbol).joined()
        return prefix + (Self.keys.first { $0.code == key }?.symbol ?? "")
    }

    var idleInterval: TimeInterval { TimeInterval(idleMinutes) * 60 }

    @MainActor var rescueLabel: String { tr("cover.rescueMenu", shortcut, holdSeconds) }
    @MainActor var idleLabel: String { tr("cover.idleMenu", idleMinutes) }

    private static let preference = "coverSettings"
    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: preference),
              let value = try? JSONDecoder().decode(Self.self, from: data), value.isValid else {
            return Self()
        }
        return value
    }

    func save(to defaults: UserDefaults = .standard) {
        guard isValid, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.preference)
    }
}

/// Poll hardware flags independently of the event tap, the password parser and AppKit.
final class RescueSwitch {
    struct Hold {
        private let settings: CoverSettings
        private var started: Double?
        private var lastSample: Double?

        init(settings: CoverSettings = CoverSettings()) {
            self.settings = settings
        }

        mutating func triggered(flags: CGEventFlags, now: Double,
                                keyDown: (CGKeyCode) -> Bool = { CGEventSource.keyState(.hidSystemState, key: $0) }) -> Bool {
            defer { lastSample = now }
            guard flags.intersection(CoverSettings.modifierMask) == settings.flags,
                  settings.key.map(keyDown) ?? true else {
                started = nil
                return false
            }
            // A suspended process cannot attest that the keys stayed down.
            if let lastSample, now - lastSample > 1 { started = nil }
            if let started { return now - started >= Double(settings.holdSeconds) }
            started = now
            return false
        }
    }

    private let queue = DispatchQueue(label: "local.backgroundlock.rescue")
    private let timer: DispatchSourceTimer
    private var hold: Hold

    init(allowChord: Bool, trialDeadline: TimeInterval?, settings: CoverSettings = CoverSettings(),
         exitApp: @escaping () -> Void = { _exit(0) }) {
        hold = Hold(settings: settings)
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self, !self.timer.isCancelled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            // The main thread normally dismisses the trial. Give it two seconds to clean up.
            if let trialDeadline, now >= trialDeadline + 2 {
                exitApp()
                return
            }
            guard allowChord else { return }
            let flags = CGEventSource.flagsState(.hidSystemState)
            if self.hold.triggered(flags: flags, now: now) {
                // Exit just this process even when the main run loop is stuck.
                exitApp()
            }
        }
        timer.resume()
    }

    func stop() {
        queue.sync { timer.cancel() }
    }
}
