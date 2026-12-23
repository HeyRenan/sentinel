import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum PasswordAuth {
    static let currentAlgorithm = "pbkdf2-sha256"
    static let defaultIterations = 200_000
    static let maxIterations = 10_000_000
    static let keyByteCount = 32

    static func pbkdf2Hash(password: String, salt: Data, iterations: Int) -> Data {
        guard !password.isEmpty,
              !salt.isEmpty,
              iterations >= 1,
              iterations <= maxIterations else {
            return Data()
        }
        let passwordBytes = Array(password.utf8)
        var derived = [UInt8](repeating: 0, count: keyByteCount)
        let status = derived.withUnsafeMutableBytes { derivedBuf in
            salt.withUnsafeBytes { saltBuf in
                passwordBytes.withUnsafeBytes { pwBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwBuf.bindMemory(to: Int8.self).baseAddress,
                        passwordBytes.count,
                        saltBuf.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedBuf.bindMemory(to: UInt8.self).baseAddress,
                        keyByteCount
                    )
                }
            }
        }
        return status == kCCSuccess ? Data(derived) : Data()
    }

    static func legacyHash(password: String, salt: Data, iterations: Int) -> Data {
        guard !password.isEmpty, !salt.isEmpty, iterations >= 1, iterations <= maxIterations else {
            return Data()
        }
        var digest = salt + Data(password.utf8)
        for _ in 0..<iterations {
            digest = Data(SHA256.hash(data: digest))
        }
        return digest
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }

    static func makeAuthPayload(password: String) -> Data? {
        guard !password.isEmpty else { return nil }
        var saltBytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes) == errSecSuccess else {
            return nil
        }
        let salt = Data(saltBytes)
        let digest = pbkdf2Hash(password: password, salt: salt, iterations: defaultIterations)
        guard !digest.isEmpty else { return nil }
        let obj: [String: Any] = [
            "alg": currentAlgorithm,
            "salt": salt.base64EncodedString(),
            "iters": defaultIterations,
            "hash": digest.base64EncodedString(),
        ]
        return try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }

    static func verify(password: String, authData: Data) -> (isValid: Bool, needsUpgrade: Bool) {
        guard !password.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: authData) as? [String: Any],
              let saltB64 = obj["salt"] as? String,
              let salt = Data(base64Encoded: saltB64),
              !salt.isEmpty,
              let iters = obj["iters"] as? Int,
              iters >= 1,
              iters <= maxIterations,
              let hashB64 = obj["hash"] as? String,
              let expected = Data(base64Encoded: hashB64),
              !expected.isEmpty else {
            return (false, false)
        }
        if let alg = obj["alg"] as? String {
            guard alg == currentAlgorithm else { return (false, false) }
            let candidate = pbkdf2Hash(password: password, salt: salt, iterations: iters)
            return (constantTimeEqual(candidate, expected), false)
        }
        let legacyCandidate = legacyHash(password: password, salt: salt, iterations: iters)
        let valid = constantTimeEqual(legacyCandidate, expected)
        return (valid, valid)
    }

    static func makeAuthPayloadAsync(password: String) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            makeAuthPayload(password: password)
        }.value
    }

    static func verifyAsync(password: String, authData: Data) async -> (isValid: Bool, needsUpgrade: Bool) {
        await Task.detached(priority: .userInitiated) {
            verify(password: password, authData: authData)
        }.value
    }
}

enum KeychainAuthStore {
    static let defaultService = "com.sentinel.panel.auth"
    static let defaultAccount = "panel-password"

    private static func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load(service: String = defaultService, account: String = defaultAccount) -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }
        return result as? Data
    }

    static func save(_ data: Data, service: String = defaultService, account: String = defaultAccount) -> Bool {
        let query = baseQuery(service: service, account: account)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess {
            return true
        }
        guard status == errSecItemNotFound else {
            return false
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete(service: String = defaultService, account: String = defaultAccount) -> Bool {
        let status = SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum BiometricAuth {
    static var canUseBiometrics: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    static func authenticate(reason: String, completion: @escaping @Sendable (Bool) -> Void) {
        let context = LAContext()
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, _ in
            completion(success)
        }
    }
}
