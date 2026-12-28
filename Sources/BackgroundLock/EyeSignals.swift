import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ScreenCaptureKit

struct EyeSignals {
    var pointerAge: Double
    var keyboardAge: Double
    var visualChange: Bool

    static func read(visualChange: Bool) -> EyeSignals {
        func age(_ types: [CGEventType]) -> Double {
            types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
                .filter { $0.isFinite && $0 >= 0 }.min() ?? .infinity
        }
        return EyeSignals(pointerAge: age([.mouseMoved, .scrollWheel, .leftMouseDown, .rightMouseDown,
                                            .otherMouseDown, .leftMouseDragged, .rightMouseDragged]),
                          keyboardAge: age([.keyDown, .flagsChanged]), visualChange: visualChange)
    }

    func age(_ rules: EyeRules) -> TimeInterval {
        min(rules.pointer ? pointerAge : .infinity,
            rules.keyboard ? keyboardAge : .infinity,
            rules.screenChanges && visualChange ? 0 : .infinity)
    }

    func used(within interval: Double, rules: EyeRules) -> Bool {
        rules.mode != .smart || age(rules) < interval
    }
}

/// Keep short pauses in the same work session. Don't inherit events from before
/// a break, screen cover, sleep, or a change in detection mode.
struct ActivityWindow {
    private var lastInput: Date?

    /// Return the quiet part of the sample. A keystroke at the end of a full
    /// five-minute absence must not turn the preceding five seconds into work.
    mutating func idleRange(at date: Date, interval: TimeInterval,
                            input: EyeSignals, rules: EyeRules) -> Range<Date>? {
        if rules.fixed { lastInput = nil; return nil }
        let start = date.addingTimeInterval(-interval)
        guard interval > 0, interval <= 90 else { lastInput = nil; return min(start, date)..<date }
        guard rules.mode == .smart else { lastInput = nil; return nil }
        let quietFrom = max(start, lastInput?.addingTimeInterval(Double(rules.idleGrace)) ?? start)
        var quietUntil = date
        if input.used(within: interval, rules: rules) {
            quietUntil = date.addingTimeInterval(-input.age(rules).rounded())
            lastInput = quietUntil
        }
        return quietFrom < quietUntil ? quietFrom..<quietUntil : nil
    }
}

/// Opt-in sampling for video/reading. Only the previous 32x18 luma grid is
/// retained in memory. Never sample behind the password curtain.
@MainActor
final class VisualActivity {
    private var previous: [UInt8]?
    private var request: Task<Void, Never>?
    private var changed = false
    private var next = Date.distantPast
    private(set) var unavailable = false

    func reset() {
        request?.cancel()
        request = nil
        previous = nil
        changed = false
        next = .distantPast
        unavailable = false
    }

    func consume() -> Bool {
        defer { changed = false }
        return changed
    }

    func sample(at date: Date) {
        guard request == nil, date >= next else { return }
        next = date.addingTimeInterval(15)
        guard CGPreflightScreenCaptureAccess() else { unavailable = true; previous = nil; return }
        guard !IsSecureEventInputEnabled() else { previous = nil; return }
        request = Task { [weak self] in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
                    self?.request = nil
                    return
                }
                guard !IsSecureEventInputEnabled() else {
                    self?.previous = nil
                    self?.request = nil
                    return
                }
                let excluded = content.applications.filter { $0.processID == getpid() }
                let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
                let config = SCStreamConfiguration()
                config.width = 32
                config.height = 18
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                try Task.checkCancellation()
                guard let self else { return }
                defer { self.request = nil }
                guard !IsSecureEventInputEnabled() else { self.previous = nil; return }
                let space = CGColorSpaceCreateDeviceGray()
                guard let context = CGContext(data: nil, width: 32, height: 18, bitsPerComponent: 8,
                                              bytesPerRow: 32, space: space, bitmapInfo: 0),
                      let data = context.data else { return }
                context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 18))
                let grid = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 576))
                if let previous, Self.differs(previous, grid) { changed = true }
                previous = grid
                unavailable = false
            } catch {
                if !Task.isCancelled {
                    self?.previous = nil
                    self?.unavailable = true
                    self?.request = nil
                }
            }
        }
    }

    nonisolated static func differs(_ old: [UInt8], _ new: [UInt8]) -> Bool {
        guard old.count == new.count, !old.isEmpty else { return false }
        let pixels = zip(old, new).filter { abs(Int($0) - Int($1)) > 12 }.count
        return pixels * 100 >= old.count * 5
    }
}
