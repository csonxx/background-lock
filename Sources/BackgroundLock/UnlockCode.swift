import Carbon.HIToolbox
import CoreGraphics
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

    static let length = 4...18

    // The cover never takes focus from the automation app. Use physical US key
    // positions so switching the app's input method cannot change the password.
    private static let keys: [Int64: (plain: UInt8, shifted: UInt8)] = {
        var result: [Int64: (plain: UInt8, shifted: UInt8)] = [:]
        func row(_ codes: [Int], _ plain: String, _ shifted: String) {
            for (key, pair) in zip(codes, zip(plain.utf8, shifted.utf8)) {
                result[Int64(key)] = pair
            }
        }
        row([kVK_ANSI_Grave, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
             kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0, kVK_ANSI_Minus,
             kVK_ANSI_Equal], "`1234567890-=", "~!@#$%^&*()_+")
        row([kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_R, kVK_ANSI_T, kVK_ANSI_Y,
             kVK_ANSI_U, kVK_ANSI_I, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_LeftBracket,
             kVK_ANSI_RightBracket, kVK_ANSI_Backslash], "qwertyuiop[]\\", "QWERTYUIOP{}|")
        row([kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
             kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_Semicolon, kVK_ANSI_Quote],
            "asdfghjkl;'", "ASDFGHJKL:\"")
        row([kVK_ANSI_Z, kVK_ANSI_X, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_B, kVK_ANSI_N,
             kVK_ANSI_M, kVK_ANSI_Comma, kVK_ANSI_Period, kVK_ANSI_Slash], "zxcvbnm,./", "ZXCVBNM<>?")
        row([kVK_Space, kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3,
             kVK_ANSI_Keypad4, kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7,
             kVK_ANSI_Keypad8, kVK_ANSI_Keypad9, kVK_ANSI_KeypadDecimal, kVK_ANSI_KeypadMultiply,
             kVK_ANSI_KeypadPlus, kVK_ANSI_KeypadDivide, kVK_ANSI_KeypadMinus, kVK_ANSI_KeypadEquals],
            " 0123456789.*+/-=", " 0123456789.*+/-=")
        return result
    }()

    static func character(for key: Int64, flags: CGEventFlags) -> UInt8? {
        guard let pair = keys[key] else { return nil }
        let caps = flags.contains(.maskAlphaShift) && (97...122).contains(pair.plain)
        return flags.contains(.maskShift) != caps ? pair.shifted : pair.plain
    }

    private let password: Data
    private var entered = Data()
    private var excessCharacters = 0
    private var failures = 0
    private var retryAt: TimeInterval = 0
    private var entryDeadline: TimeInterval?
    private var incorrect = false

    init(password: Data) {
        self.password = password
    }

    static func isValid(_ password: Data) -> Bool {
        length.contains(password.count) && password.allSatisfy { (0x20...0x7E).contains($0) }
    }

    mutating func cancelEntry() {
        entered.removeAll()
        excessCharacters = 0
        incorrect = false
        entryDeadline = nil
    }

    mutating func feedback(now: TimeInterval) -> Feedback {
        if now < retryAt { return .wait(Int(ceil(retryAt - now))) }
        guard let entryDeadline, now < entryDeadline else {
            cancelEntry()
            return .idle
        }
        if excessCharacters > 0 { return .tooLong }
        return incorrect ? .incorrect : .typing(entered.count)
    }

    mutating func keyDown(_ key: Int64, flags: CGEventFlags = [], now: TimeInterval) -> Feedback? {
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
            if excessCharacters > 0 { excessCharacters -= 1 }
            else if !entered.isEmpty { entered.removeLast() }
        case Int64(kVK_Return), Int64(kVK_ANSI_KeypadEnter):
            guard !entered.isEmpty else { return nil }
            let matches = excessCharacters == 0 && entered == password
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
            guard let character = Self.character(for: key, flags: flags) else { return nil }
            if entered.count < Self.length.upperBound {
                entered.append(character)
            } else {
                excessCharacters += 1
            }
        }
        incorrect = false
        entryDeadline = now + 15
        return excessCharacters == 0 ? .typing(entered.count) : .tooLong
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
        guard UnlockCode.isValid(password) else { throw error(errSecParam) }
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
