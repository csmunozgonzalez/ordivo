import Foundation
import Security

/// API keys kept out of brain.json.
enum SecretName: String, CaseIterable {
    case ollamaAPIKey
    case geminiAPIKey
}

extension AppSettings {
    subscript(secret name: SecretName) -> String {
        get {
            switch name {
            case .ollamaAPIKey: return ollamaAPIKey
            case .geminiAPIKey: return geminiAPIKey
            }
        }
        set {
            switch name {
            case .ollamaAPIKey: ollamaAPIKey = newValue
            case .geminiAPIKey: geminiAPIKey = newValue
            }
        }
    }
}

extension AppSettings {
    /// The only saved key the chosen AI needs, if any. Reading a key can make macOS ask for the
    /// Keychain password, so the others are never touched.
    var secretInUse: SecretName? {
        switch aiProvider {
        case .none: return nil
        case .ollama:
            let host = URL(string: ollamaBaseURL)?.host?.lowercased() ?? ""
            return ["", "localhost", "127.0.0.1", "[::1]", "::1"].contains(host) ? nil : .ollamaAPIKey
        case .ollamaCloud: return ollamaCloudUseLocalProxy ? nil : .ollamaAPIKey
        case .gemini: return .geminiAPIKey
        }
    }

    /// The Ollama key, only when the chosen AI uses it.
    var ollamaKeyInUse: String { secretInUse == .ollamaAPIKey ? ollamaAPIKey : "" }

    /// Ollama Cloud is contacted only when it is the chosen AI.
    var ollamaCloudURLInUse: String? { aiProvider == .ollamaCloud ? ollamaCloudBaseURL : nil }
}

protocol SecretStoring: AnyObject {
    /// The stored key, or nil when there is none or it cannot be read.
    func value(_ name: SecretName) -> String?
    /// What this process already read or wrote, without asking the store again.
    func cachedValue(_ name: SecretName) -> String?
    /// Stores the key, or removes it when empty. False when the store refused.
    @discardableResult func set(_ value: String, for name: SecretName) -> Bool
}

/// Generic passwords in the login Keychain, service com.cristianmunoz.ordivo.
/// Ordivo is signed locally and its signature changes with every build, so after a rebuild
/// macOS asks once for permission the first time the app reads a key.
final class KeychainSecretStore: SecretStoring {
    static let shared = KeychainSecretStore(service: "com.cristianmunoz.ordivo")

    private let service: String
    private let lock = NSLock()
    private var cache: [SecretName: String] = [:]

    init(service: String) {
        self.service = service
    }

    private func query(_ name: SecretName) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name.rawValue]
    }

    func cachedValue(_ name: SecretName) -> String? {
        lock.lock(); defer { lock.unlock() }
        return cache[name]
    }

    func value(_ name: SecretName) -> String? {
        if let known = cachedValue(name) { return known.isEmpty ? nil : known }
        var search = query(name)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        let found: String
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else { return nil }
            found = text
        case errSecItemNotFound:
            found = ""
        default:
            return nil // Denied or locked: ask again next time.
        }
        lock.lock(); cache[name] = found; lock.unlock()
        return found.isEmpty ? nil : found
    }

    @discardableResult
    func set(_ value: String, for name: SecretName) -> Bool {
        if cachedValue(name) == value { return true }
        let item = query(name)
        let status: OSStatus
        if value.isEmpty {
            let deleted = SecItemDelete(item as CFDictionary)
            status = deleted == errSecItemNotFound ? errSecSuccess : deleted
        } else {
            let data = Data(value.utf8)
            var updated = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if updated == errSecItemNotFound {
                var add = item
                add[kSecValueData as String] = data
                add[kSecAttrLabel as String] = "Ordivo · \(name.rawValue)"
                updated = SecItemAdd(add as CFDictionary, nil)
            }
            status = updated
        }
        guard status == errSecSuccess else { return false }
        lock.lock(); cache[name] = value; lock.unlock()
        return true
    }
}

/// For tests and isolated instances: never touches the Keychain.
final class MemorySecretStore: SecretStoring {
    private(set) var values: [SecretName: String] = [:]
    var refuses = false

    func value(_ name: SecretName) -> String? { values[name].flatMap { $0.isEmpty ? nil : $0 } }
    func cachedValue(_ name: SecretName) -> String? { values[name] }

    @discardableResult
    func set(_ value: String, for name: SecretName) -> Bool {
        guard !refuses else { return false }
        values[name] = value
        return true
    }
}
