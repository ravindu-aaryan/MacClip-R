import CryptoKit
import Foundation
import Security

/// A sealer whose key has to be fetched before files are read or written.
protocol HistoryKeyUnlocking: DataSealing {
    /// Fetches the key. A new one is made only if `mayCreate` is true and there is none.
    func unlock(mayCreate: Bool) throws
}

/// What marks sealed data.
enum HistorySealedFormat {
    static let prefix = Data("CVH1".utf8)

    /// True also for a file that exists but cannot be read, so that it is never taken for plain.
    static func isSealedFile(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try handle.read(upToCount: prefix.count) == prefix
        } catch {
            return true
        }
    }
}

enum HistoryKeyError: Error, Equatable {
    case missing
    case unusable
    case keychain(OSStatus)
}

/// The two Keychain calls; faked in tests.
struct HistoryKeychain: Sendable {
    var read: @Sendable () -> (status: OSStatus, key: Data?)
    var add: @Sendable (Data) -> OSStatus

    /// The login keychain. The data protection keychain needs entitlements, which the app does not have.
    static func system(service: String, account: String) -> HistoryKeychain {
        HistoryKeychain(
            read: {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account,
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne,
                ]
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                return (status, result as? Data)
            },
            add: { key in
                var attributes: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account,
                    kSecAttrLabel as String: "ClipVoice history key",
                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                    kSecValueData as String: key,
                ]
                let status = SecItemAdd(attributes as CFDictionary, nil)
                guard status == errSecParam else { return status }
                // In case the login keychain refuses the accessibility attribute.
                attributes[kSecAttrAccessible as String] = nil
                return SecItemAdd(attributes as CFDictionary, nil)
            })
    }
}

/// AES-GCM with a random 256-bit key kept in the Keychain, never synced. The key is read once
/// and kept in memory; a refusal is remembered too, so macOS does not ask again and again.
public final class KeychainSealer: DataSealing, HistoryKeyUnlocking, @unchecked Sendable {
    private let keychain: HistoryKeychain
    private let lock = NSLock()
    private var cached: Result<SymmetricKey, HistoryKeyError>?

    public convenience init(service: String = "com.clipvoice.app", account: String = "history-key") {
        self.init(keychain: .system(service: service, account: account))
    }

    init(keychain: HistoryKeychain) {
        self.keychain = keychain
    }

    func unlock(mayCreate: Bool) throws {
        _ = try key(mayCreate: mayCreate)
    }

    public func seal(_ data: Data) throws -> Data {
        let box = try AES.GCM.seal(data, using: key(mayCreate: false))
        guard let combined = box.combined else { throw HistoryKeyError.unusable }
        return HistorySealedFormat.prefix + combined
    }

    /// Data without the prefix was written before encryption and is returned as it is.
    public func open(_ data: Data) throws -> Data {
        guard data.starts(with: HistorySealedFormat.prefix) else { return data }
        let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(HistorySealedFormat.prefix.count)))
        return try AES.GCM.open(box, using: key(mayCreate: false))
    }

    private func key(mayCreate: Bool) throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return try cached.get() }
        var found = keychain.read()
        if found.status == errSecItemNotFound {
            // Not remembered: a later call may be allowed to create the key.
            guard mayCreate else { throw HistoryKeyError.missing }
            let new = SymmetricKey(size: .bits256)
            let status = keychain.add(new.withUnsafeBytes { Data($0) })
            switch status {
            case errSecSuccess:
                cached = .success(new)
                return new
            case errSecDuplicateItem:
                found = keychain.read()
            default:
                // A key that is not stored must never seal anything.
                found = (status, nil)
            }
        }
        let result: Result<SymmetricKey, HistoryKeyError>
        if found.status != errSecSuccess {
            result = .failure(.keychain(found.status))
        } else if let data = found.key, data.count == 32 {
            result = .success(SymmetricKey(data: data))
        } else {
            result = .failure(.unusable)
        }
        cached = result
        return try result.get()
    }
}
