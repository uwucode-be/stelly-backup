import Foundation
import Security

public protocol SecretStore: Sendable {
    func get(_ id: UUID) throws -> String?
    func set(_ value: String, for id: UUID) throws
    func delete(_ id: UUID) throws
    /// True when reading would put a window in front of the person.
    func needsAuthorization(_ id: UUID) -> Bool
}

/// Asks for each password (macOS may show its window), then returns those it would ask
/// for again: "Autoriser" only lasts once, "Toujours autoriser" is needed.
public func stillLocked(_ ids: [UUID], secrets: any SecretStore) -> [UUID] {
    ids.filter {
        _ = try? secrets.get($0)
        return secrets.needsAuthorization($0)
    }
}

public struct KeychainError: Error { public let status: OSStatus }

public struct KeychainStore: SecretStore {
    let service: String
    public init(service: String = "local.stelly.backup") { self.service = service }
    private static let probeLock = NSLock()

    /// True when macOS would show a password window, e.g. after the app was updated.
    /// An automatic run must not sit blocked behind it.
    public func needsAuthorization(_ id: UUID) -> Bool {
        // The flag is process-wide: two probes must not restore it under each other.
        Self.probeLock.lock()
        defer { Self.probeLock.unlock() }
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        do { _ = try get(id) } catch { return true }
        return false
    }

    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }

    public func get(_ id: UUID) throws -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    public func set(_ value: String, for id: UUID) throws {
        let data = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query(id) as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(id).merging(data) { a, _ in a } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}

public final class MemoryStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UUID: String] = [:]
    public init() {}
    private var lockedIDs: Set<UUID> = []
    public func lock(_ id: UUID) { lock.withLock { _ = lockedIDs.insert(id) } }
    public func needsAuthorization(_ id: UUID) -> Bool { lock.withLock { lockedIDs.contains(id) } }
    public func get(_ id: UUID) -> String? { lock.withLock { values[id] } }
    public func set(_ value: String, for id: UUID) { lock.withLock { values[id] = value } }
    public func delete(_ id: UUID) { lock.withLock { values[id] = nil } }
}

public func generatePassword() -> String {
    // 32 symbols, so one byte mod 32 is unbiased; no look-alike characters.
    let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789A")
    var bytes = [UInt8](repeating: 0, count: 32)
    precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
    return String(bytes.map { alphabet[Int($0) % alphabet.count] })
}
