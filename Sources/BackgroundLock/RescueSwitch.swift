import CoreGraphics
import Darwin
import Foundation

/// Poll hardware flags independently of the event tap, the password parser and AppKit.
final class RescueSwitch {
    struct Hold {
        private static let chord: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        private var started: Double?
        private var lastSample: Double?

        mutating func triggered(flags: CGEventFlags, now: Double) -> Bool {
            defer { lastSample = now }
            guard flags.contains(Self.chord) else {
                started = nil
                return false
            }
            // A suspended process cannot attest that the keys stayed down.
            if let lastSample, now - lastSample > 1 { started = nil }
            if let started { return now - started >= 8 }
            started = now
            return false
        }
    }

    private let queue = DispatchQueue(label: "local.backgroundlock.rescue")
    private let timer: DispatchSourceTimer
    private var hold = Hold()

    init(allowChord: Bool, trialDeadline: TimeInterval?, exitApp: @escaping () -> Void = { _exit(0) }) {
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
