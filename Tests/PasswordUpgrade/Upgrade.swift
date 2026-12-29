import Foundation
import Security

// A temporary generic password belongs to this test's UUID. No access to the
// app's Keychain record, preferences, UI, or keyboard monitoring is needed.
@main
enum Upgrade {
    private struct NoKeychain: LegacyPasswordReading {
        func status() -> PasswordStatus { fatalError("Unexpected Keychain lookup after migration") }
        func read() throws -> Data? { fatalError("Unexpected Keychain read after migration") }
    }

    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let service = "local.backgroundlock.tests." + directory.lastPathComponent
        let defaults = UserDefaults(suiteName: service)!
        let original = Data(" Demo#0! ".utf8)
        let changed = Data("Demo-New#2".utf8)

        #if MIGRATE
        let legacy = LegacyKeychain(service: service)
        let store = PasswordStore(directory: directory, defaults: defaults, legacy: legacy)
        let query = [kSecClass as String: kSecClassGenericPassword,
                     kSecAttrService as String: service,
                     kSecAttrAccount as String: "unlock-code"] as [String: Any]
        var item = query
        item[kSecValueData as String] = original
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
        defer {
            let removal = SecItemDelete(query as CFDictionary)
            defaults.removePersistentDomain(forName: service)
            precondition(removal == errSecSuccess && legacy.status() == .missing)
            print("Removed temporary Keychain item.")
        }
        precondition(store.status() == .legacy)
        let verifier = try store.load()
        precondition(verifier?.matches(original) == true && store.status() == .configured)
        FileHandle.standardOutput.write(Data("A: Migrated an actual login Keychain item. Original password accepted.\n".utf8))
        for executable in CommandLine.arguments.dropFirst(2) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [directory.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableRuntimeMismatch) }
        }
        let unchanged = try legacy.read()
        precondition(unchanged == original)
        print("A: Original Keychain item unchanged after both upgrades.")
        #else
        let store = PasswordStore(directory: directory, defaults: defaults, legacy: NoKeychain())
        precondition(store.status() == .configured)
        let verifier = try store.load()
        #if UPDATE
        precondition(verifier?.matches(original) == true && verifier?.matches(changed) == false)
        try store.save(changed)
        print("B: Original accepted, wrong rejected, password changed. Zero Keychain calls.")
        #else
        precondition(verifier?.matches(changed) == true && verifier?.matches(original) == false)
        print("C: Changed password accepted, original rejected. Zero Keychain calls.")
        #endif
        #endif
    }
}
