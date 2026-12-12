import Foundation
import Security

/// The app's own generic-password items, read through an in-memory cache.
///
/// Every access to the file-based login keychain leaks a VM copy of the keychain
/// database inside Security.framework, so reading these items on each refresh
/// grew the app to several gigabytes over a few days. Only this app writes these
/// services, so after the first read the cache is authoritative: reads are served
/// from memory and writes reach the keychain only when the value changes.
enum KeychainStore {
    private struct Key: Hashable {
        var service: String
        var account: String
    }

    private static let lock = NSLock()
    /// `.some(nil)` records a confirmed miss.
    private static var cache: [Key: Data?] = [:]

    static func read(service: String, account: String) -> Data? {
        let key = Key(service: service, account: account)
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[key] { return cached }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        let data = status == errSecSuccess ? item as? Data : nil
        // A locked or unavailable keychain is not a miss; ask again next time.
        if status == errSecSuccess || status == errSecItemNotFound {
            cache[key] = .some(data)
        }
        return data
    }

    static func write(_ data: Data, service: String, account: String) {
        let key = Key(service: service, account: account)
        lock.lock()
        defer { lock.unlock() }
        if case .some(.some(let cached)) = cache[key], cached == data { return }
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        var status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = identity
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status == errSecSuccess {
            cache[key] = .some(data)
        } else {
            cache[key] = nil
        }
    }

    static func delete(service: String, account: String) {
        let key = Key(service: service, account: account)
        lock.lock()
        defer { lock.unlock() }
        if case .some(.none) = cache[key] { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        cache[key] = (status == errSecSuccess || status == errSecItemNotFound) ? .some(nil) : nil
    }
}
