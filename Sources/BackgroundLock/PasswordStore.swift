import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum PasswordStatus: Equatable, Sendable {
    case checking, missing, legacy, configured, unavailable

    var isSet: Bool { self == .configured || self == .legacy }

    init(result: OSStatus) {
        switch result {
        case errSecSuccess: self = .legacy
        case errSecItemNotFound: self = .missing
        default: self = .unavailable
        }
    }
}

// Version 1 fixes the work factor and field sizes. Never accept a work factor
// from disk or treat a damaged / newer record as a fresh installation.
struct PasswordVerifier: Sendable, Equatable {
    enum PasswordError: Error { case invalidPassword }
    private static let version = Data("MV01".utf8)
    private static let saltSize = 16
    private static let keySize = 32
    private let salt: Data
    private let key: Data

    init(password: Data) throws {
        guard UnlockCode.isValid(password) else { throw PasswordError.invalidPassword }
        var bytes = [UInt8](repeating: 0, count: Self.saltSize)
        guard SecRandomCopyBytes(kSecRandomDefault, Self.saltSize, &bytes) == errSecSuccess else {
            throw CocoaError(.fileWriteUnknown)
        }
        salt = Data(bytes)
        key = try Self.derive(password, salt: salt)
    }

    private static func derive(_ password: Data, salt: Data) throws -> Data {
        var result = [UInt8](repeating: 0, count: keySize)
        let status = password.withUnsafeBytes { pass in
            salt.withUnsafeBytes { bytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                      pass.bindMemory(to: Int8.self).baseAddress, pass.count,
                                      bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                                      CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                                      &result, keySize)
            }
        }
        guard status == kCCSuccess else { throw CocoaError(.fileWriteUnknown) }
        return Data(result)
    }

    func matches(_ password: Data) -> Bool {
        guard UnlockCode.isValid(password), let candidate = try? Self.derive(password, salt: salt) else {
            return false
        }
        return candidate.withUnsafeBytes { lhs in
            key.withUnsafeBytes { rhs in
                timingsafe_bcmp(lhs.baseAddress, rhs.baseAddress, Self.keySize) == 0
            }
        }
    }

    // Checksum for accidental corruption, not an authentication boundary.
    var encoded: Data {
        let payload = Self.version + salt + key
        return payload + Data(SHA256.hash(data: payload))
    }

    init(encoded: Data) throws {
        let payload = encoded.dropLast(SHA256.byteCount)
        guard payload.count == Self.version.count + Self.saltSize + Self.keySize,
              payload.starts(with: Self.version),
              encoded.suffix(SHA256.byteCount).elementsEqual(SHA256.hash(data: payload)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        salt = Data(payload.dropFirst(Self.version.count).prefix(Self.saltSize))
        key = Data(payload.suffix(Self.keySize))
    }
}

protocol LegacyPasswordReading {
    func status() -> PasswordStatus
    func read() throws -> Data?
}

// Read-only bridge for versions through 0.9.2. Never change the old item's ACL
// or delete it. An older installation may still need it after a rollback.
struct LegacyKeychain: LegacyPasswordReading {
    var service = "local.backgroundlock"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "unlock-code"]
    }

    func status() -> PasswordStatus {
        let context = LAContext()
        context.interactionNotAllowed = true
        var attributes = query
        attributes[kSecUseAuthenticationContext as String] = context
        attributes[kSecReturnAttributes as String] = true
        return PasswordStatus(result: SecItemCopyMatching(attributes as CFDictionary, nil))
    }

    func read() throws -> Data? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        guard let password = item as? Data, UnlockCode.isValid(password) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode))
        }
        return password
    }
}

struct PasswordStore {
    static var local: PasswordStore {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return PasswordStore(directory: root.appendingPathComponent("local.backgroundlock/Credentials"),
                             defaults: .standard, legacy: LegacyKeychain())
    }

    let directory: URL
    let defaults: UserDefaults
    let legacy: any LegacyPasswordReading
    private let migratedKey = "hasLocalUnlockVerifier"
    var file: URL { directory.appendingPathComponent("unlock.verifier") }

    // Idle cover must never prompt or try to migrate on a timer.
    func current() throws -> PasswordVerifier? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? Int, size <= 1024 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return try PasswordVerifier(encoded: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile where !defaults.bool(forKey: migratedKey) {
            return nil
        }
    }

    func status() -> PasswordStatus {
        do {
            return try current() == nil ? legacy.status() : .configured
        } catch {
            return .unavailable
        }
    }

    // Called only for an explicit Cover Now or Enable Idle Cover action.
    func load() throws -> PasswordVerifier? {
        if let existing = try current() {
            if !defaults.bool(forKey: migratedKey) { defaults.set(true, forKey: migratedKey) }
            return existing
        }
        guard let password = try legacy.read() else { return nil }
        return try save(password)
    }

    @discardableResult
    func save(_ password: Data) throws -> PasswordVerifier {
        let verifier = try PasswordVerifier(password: password)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let attributes = try manager.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.ownerAccountID] as? UInt32 == getuid(),
              attributes[.posixPermissions] as? Int == 0o700 else { throw CocoaError(.fileWriteNoPermission) }
        let temp = directory.appendingPathComponent(UUID().uuidString)
        let descriptor = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { try? manager.removeItem(at: temp) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: verifier.encoded)
        try handle.synchronize()
        try handle.close()
        // Verify the staged bytes against the supplied password before replacing anything.
        let staged = try PasswordVerifier(encoded: Data(contentsOf: temp))
        guard staged.matches(password) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(temp.path, file.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defaults.set(true, forKey: migratedKey)
        return staged
    }
}
