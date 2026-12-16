import Foundation
import Security

/// One thing kept in the keychain, never in `UserDefaults` and never in a
/// backup. Readable after the first unlock, so an upload that starts as the
/// app goes away still finds it once the phone is locked. On this device
/// only: another iPhone set up from this one's backup does not have it.
nonisolated struct KeychainEntry: Sendable {
    /// What the keychain said instead: before the first unlock it gives
    /// nothing out. Not the same as having nothing.
    struct Failure: Error, Equatable {
        let status: OSStatus
    }

    /// Nil where there is none.
    var read: @Sendable () throws -> String?
    /// Nil takes it away.
    var write: @Sendable (String?) throws -> Void

    static func kept(as account: String) -> KeychainEntry {
        let name = [
            kSecClass as String: kSecClassGenericPassword as String,
            kSecAttrService as String: "HippoTrophy.sync",
            kSecAttrAccount as String: account,
        ]
        return KeychainEntry(
            read: {
                var query: [String: Any] = name
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                var item: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &item)
                if status == errSecItemNotFound { return nil }
                guard status == errSecSuccess, let data = item as? Data else { throw Failure(status: status) }
                return String(data: data, encoding: .utf8)
            },
            write: { text in
                let gone = SecItemDelete(name as CFDictionary)
                guard gone == errSecSuccess || gone == errSecItemNotFound else { throw Failure(status: gone) }
                guard let text else { return }
                var item: [String: Any] = name
                item[kSecValueData as String] = Data(text.utf8)
                item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                let added = SecItemAdd(item as CFDictionary, nil)
                guard added == errSecSuccess else { throw Failure(status: added) }
            }
        )
    }

    /// What the server gave for the password, which itself is not kept.
    static let serverToken = KeychainEntry.kept(as: "server-token")
    /// What this device goes by on the server — see `SyncAnchor.device`.
    static let device = KeychainEntry.kept(as: "device")
}

/// Where the WebDAV password lives.
nonisolated struct SyncSecrets: Sendable {
    var read: @Sendable () -> String?
    var write: @Sendable (String?) -> Bool

    static let keychain: SyncSecrets = {
        let entry = KeychainEntry.kept(as: "webdav")
        return SyncSecrets(
            read: { try? entry.read() },
            write: { (try? entry.write($0)) != nil }
        )
    }()
}
