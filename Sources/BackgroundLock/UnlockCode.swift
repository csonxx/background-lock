import Carbon.HIToolbox
import Foundation
import Security

struct UnlockCode {
    enum Feedback: Equatable {
        case idle
        case typing(Int)
        case tooLong
        case releasing
        case incorrect
        case wait(Int)
        case unlocked
    }

    static let length = 6...12
    private static let numberRow = [
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
        kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
    ].map(Int64.init)
    private static let numberPad = [
        kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3,
        kVK_ANSI_Keypad4, kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7,
        kVK_ANSI_Keypad8, kVK_ANSI_Keypad9
    ].map(Int64.init)

    private let password: Data
    private var entered = Data()
    private var excessDigits = 0
    private var failures = 0
    private var retryAt: TimeInterval = 0
    private var entryDeadline: TimeInterval?
    private var incorrect = false

    init(password: Data) {
        self.password = password
    }

    static func isValid(_ password: Data) -> Bool {
        length.contains(password.count) && password.allSatisfy { (48...57).contains($0) }
    }

    mutating func cancelEntry() {
        entered.removeAll()
        excessDigits = 0
        incorrect = false
        entryDeadline = nil
    }

    mutating func feedback(now: TimeInterval) -> Feedback {
        if now < retryAt { return .wait(Int(ceil(retryAt - now))) }
        guard let entryDeadline, now < entryDeadline else {
            cancelEntry()
            return .idle
        }
        if excessDigits > 0 { return .tooLong }
        return incorrect ? .incorrect : .typing(entered.count)
    }

    mutating func keyDown(_ key: Int64, now: TimeInterval) -> Feedback? {
        let state = feedback(now: now)
        if case .wait = state { return state }
        // Require a visible response to Return before the owner starts typing a secret.
        if state == .idle {
            guard key == kVK_Return || key == kVK_ANSI_KeypadEnter else { return nil }
            entryDeadline = now + 15
            return .typing(0)
        }
        switch key {
        case Int64(kVK_Escape):
            cancelEntry()
            return .idle
        case Int64(kVK_Delete):
            if excessDigits > 0 { excessDigits -= 1 }
            else if !entered.isEmpty { entered.removeLast() }
        case Int64(kVK_Return), Int64(kVK_ANSI_KeypadEnter):
            guard !entered.isEmpty else { return nil }
            let matches = excessDigits == 0 && entered == password
            cancelEntry()
            if matches { return .unlocked }

            failures += 1
            if failures == 5 {
                failures = 0
                retryAt = now + 30
                return .wait(30)
            }
            incorrect = true
            entryDeadline = now + 15
            return .incorrect
        default:
            guard let digit = Self.numberRow.firstIndex(of: key) ?? Self.numberPad.firstIndex(of: key)
            else { return nil }
            if entered.count < Self.length.upperBound {
                entered.append(UInt8(digit + 48))
            } else {
                excessDigits += 1
            }
        }
        incorrect = false
        entryDeadline = now + 15
        return excessDigits == 0 ? .typing(entered.count) : .tooLong
    }
}

@MainActor
enum PasswordStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.backgroundlock",
        kSecAttrAccount as String: "unlock-code"
    ]

    static func load() throws -> Data? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw error(status) }
        guard let password = item as? Data, UnlockCode.isValid(password) else {
            throw error(errSecDecode)
        }
        return password
    }

    static func save(_ password: Data) throws {
        let value = [kSecValueData as String: password]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = password
            let addStatus = SecItemAdd(attributes as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw error(addStatus) }
        } else if status != errSecSuccess {
            throw error(status)
        }
    }

    private static func error(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
}
