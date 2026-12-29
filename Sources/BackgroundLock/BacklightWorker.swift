import Foundation

// The main app only owns the write ends of the pipes. Closing one (including
// on emergency _exit or a crash) tells its worker to restore the brightness.
// Keep monitor I/O off the input tap and slow adapters off the built-in path.
@MainActor
final class BacklightController {
    private var leases = [FileHandle]()

    func setDimmed(_ dim: Bool) {
        if dim {
            guard leases.isEmpty else { return }
            for group in BacklightWorker.Group.allCases {
                if let lease = start(group, recovery: false) { leases.append(lease) }
            }
        } else {
            guard !leases.isEmpty else { return }
            for file in leases { try? file.close() }
            leases.removeAll()
        }
    }

    func recoverIfNeeded() {
        guard leases.isEmpty else { return }
        for group in BacklightWorker.Group.allCases where FileManager.default.fileExists(atPath: group.file.path) {
            _ = start(group, recovery: true)
        }
    }

    private func start(_ group: BacklightWorker.Group, recovery: Bool) -> FileHandle? {
        guard let executable = Bundle.main.executableURL else { return nil }
        let child = Process()
        child.executableURL = executable
        child.arguments = [BacklightWorker.argument, group.rawValue]
        let pipe = Pipe()
        child.standardInput = pipe
        if recovery { try? pipe.fileHandleForWriting.close() }
        do {
            try child.run()
            return recovery ? nil : pipe.fileHandleForWriting
        } catch {
            // The curtain still goes black even if a helper cannot be launched.
            return nil
        }
    }
}

enum BacklightWorker {
    static let argument = "--moonveil-backlight"
    static let checkArgument = "--check-external-backlight"

    // A read-only check requested by opening the delay editor. Never run the
    // probe on the UI thread or while a test host renders offscreen previews.
    static func needsBlackFallback() async -> Bool {
        guard Bundle.main.bundleIdentifier == "local.backgroundlock",
              let executable = Bundle.main.executableURL, !Backlight.online(.external).isEmpty else { return false }
        return await Task.detached(priority: .utility) {
            let child = Process()
            child.executableURL = executable
            child.arguments = [checkArgument]
            do { try child.run() } catch { return true }
            child.waitUntilExit()
            return child.terminationStatus != 0
        }.value
    }

    static func checkExternal() -> Bool {
        let count = Backlight.online(.external).count
        let connected = Backlight.connected(.external)
        return connected.count == count && connected.allSatisfy { $0.read() != nil }
    }

    enum Group: String, CaseIterable {
        case builtin, external
        var file: URL {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("local.backgroundlock/Brightness/\(rawValue).json")
        }
    }

    static func run(_ group: Group) {
        var info = stat()
        guard fstat(STDIN_FILENO, &info) == 0, (info.st_mode & S_IFMT) == S_IFIFO else { return }
        let file = group.file
        let directory = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return }
        // Serialize a quick wake and re-dim, even across app restarts.
        let fd = open(file.path + ".lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { return }
        func active() -> Bool {
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            return poll(&descriptor, 1, 0) == 0
        }
        guard active() || FileManager.default.fileExists(atPath: file.path) else { return }
        let lights = Backlight.connected(group)
        manage(lights, file: file, active: active) {
            var byte: UInt8 = 0
            while read(STDIN_FILENO, &byte, 1) < 0 && errno == EINTR {}
        }
    }

    static func manage(_ lights: [Backlight], file: URL, active: () -> Bool, waitForWake: () -> Void) {
        var saved: [String: Float] = [:]
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file),
                  let previous = try? JSONDecoder().decode([String: Float].self, from: data) else { return }
            saved = previous
        }
        func persist() throws {
            if saved.isEmpty { try FileManager.default.removeItem(at: file) }
            else { try JSONEncoder().encode(saved).write(to: file, options: .atomic) }
        }
        func restore(_ light: Backlight) {
            guard let original = saved[light.id] else { return }
            for _ in 0..<2 {
                guard light.write(original) else { continue }
                usleep(80_000)
                if let actual = light.read(), abs(actual - original) < 0.005 {
                    saved.removeValue(forKey: light.id)
                    try? persist()
                    break
                }
            }
        }
        for light in lights { restore(light) }
        guard active() else { return }
        var changed = [Backlight]()
        for light in lights {
            guard active(), saved[light.id] == nil, let original = light.read(), active() else { continue }
            // Leave a small nonzero level on laptops so the display stays online.
            let low = light.minimum
            guard original > low else { continue }
            saved[light.id] = original
            do { try persist() } catch {
                saved.removeValue(forKey: light.id)
                continue
            }
            guard active(), light.write(low) else { restore(light); continue }
            usleep(80_000)
            guard active(), let actual = light.read(), actual < original else { restore(light); continue }
            changed.append(light)
        }
        if !changed.isEmpty, active() { waitForWake() }
        for light in changed { restore(light) }
    }
}
