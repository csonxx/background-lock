import Foundation
import Security
import XCTest
@testable import BackgroundLock

final class PasswordStoreTests: XCTestCase {
    private final class Legacy: LegacyPasswordReading {
        var password: Data?
        var denied = false
        var checks = 0
        var reads = 0

        func status() -> PasswordStatus {
            checks += 1
            return password == nil ? .missing : .legacy
        }

        func read() throws -> Data? {
            reads += 1
            if denied { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecUserCanceled)) }
            return password
        }
    }

    private func isolated(_ body: (PasswordStore, Legacy) throws -> Void) throws {
        let id = "local.backgroundlock.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: id)
        }
        let legacy = Legacy()
        try body(PasswordStore(directory: directory, defaults: defaults, legacy: legacy), legacy)
    }

    func testOldPasswordMigratesOnceAndNewerBuildsIgnoreKeychain() throws {
        try isolated { store, legacy in
            let original = Data(" aZ!?_+99 ".utf8)
            legacy.password = original
            XCTAssertEqual(store.status(), .legacy)
            XCTAssertEqual(legacy.reads, 0)
            let first = try XCTUnwrap(store.load())
            XCTAssertTrue(first.matches(original))
            XCTAssertFalse(first.matches(Data(" az!?_+99 ".utf8)))
            XCTAssertFalse(first.matches(Data("aZ!?_+99".utf8)))
            XCTAssertNil(try Data(contentsOf: store.file).range(of: original))
            for (url, mode) in [(store.directory, 0o700), (store.file, 0o600)] {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                XCTAssertEqual(attributes[.posixPermissions] as? Int, mode)
            }
            legacy.denied = true
            let upgraded = PasswordStore(directory: store.directory, defaults: store.defaults, legacy: legacy)
            XCTAssertEqual(upgraded.status(), .configured)
            XCTAssertEqual(try upgraded.load(), first)
            let changed = Data("Uprate-2!".utf8)
            try upgraded.save(changed)
            let reopened = try XCTUnwrap(store.load())
            XCTAssertTrue(reopened.matches(changed))
            XCTAssertFalse(reopened.matches(original))
            XCTAssertEqual(legacy.password, original)
            XCTAssertEqual(legacy.reads, 1)
            XCTAssertEqual(legacy.checks, 1)
        }
    }

    func testRefusedMigrationDoesNotResetOrMarkAsMigrated() throws {
        try isolated { store, legacy in
            let original = Data("0099".utf8)
            legacy.password = original
            legacy.denied = true
            XCTAssertThrowsError(try store.load())
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.file.path))
            XCTAssertEqual(store.status(), .legacy)
            legacy.denied = false
            XCTAssertTrue(try XCTUnwrap(store.load()).matches(original))
            XCTAssertEqual(legacy.reads, 2)
        }
    }

    func testMissingPasswordAndNewSetupUseFreshSaltAndPreserveLastGoodSave() throws {
        try isolated { store, legacy in
            XCTAssertEqual(store.status(), .missing)
            XCTAssertNil(try store.load())
            let password = Data("aZ-9_+@1!bcDeFgH2*".utf8)
            let first = try store.save(password)
            let second = try store.save(password)
            XCTAssertNotEqual(first.encoded, second.encoded)
            XCTAssertTrue(second.matches(password))
            XCTAssertThrowsError(try store.save(Data("bad".utf8)))
            XCTAssertEqual(try store.load(), second)
            XCTAssertEqual(legacy.reads, 1)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).count, 1)
        }
    }

    func testMissingOrDamagedFileCannotReactivateLegacyPassword() throws {
        try isolated { store, legacy in
            legacy.password = Data("old-code".utf8)
            let verifier = try store.save(Data("new-code".utf8))
            var bad = verifier.encoded
            bad[22] ^= 1
            for data in [Data(), Data("MV02".utf8), bad, Data(repeating: 42, count: 2048)] {
                try data.write(to: store.file)
                XCTAssertEqual(store.status(), .unavailable)
                XCTAssertThrowsError(try store.load())
                XCTAssertEqual(try Data(contentsOf: store.file), data)
            }
            try FileManager.default.removeItem(at: store.file)
            XCTAssertEqual(store.status(), .unavailable)
            XCTAssertThrowsError(try store.load())
            XCTAssertEqual(legacy.reads + legacy.checks, 0)
        }
    }

    func testFailedWriteAndInvalidLegacyDataCanBeRetried() throws {
        try isolated { store, legacy in
            legacy.password = Data([0, 1, 2, 3])
            XCTAssertThrowsError(try store.load())
            let valid = Data("6789".utf8)
            legacy.password = valid
            try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.directory.path)
            XCTAssertThrowsError(try store.load())
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.file.path))
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.directory.path)
            XCTAssertTrue(try XCTUnwrap(store.load()).matches(valid))
        }
    }
}
