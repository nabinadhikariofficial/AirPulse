import Foundation
import Security

struct DeviceKeys: Codable {
    struct Key: Codable { let key: String; let keyId: UInt32 }
    let keys: [String: Key]
    var ordered: [Key] { [keys["primaryKey"], keys["secondaryKey"]].compactMap { $0 } }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 16_384, let value = try? JSONDecoder().decode(Self.self, from: data),
              value.ordered.count == 2, value.ordered[0].keyId != value.ordered[1].keyId,
              value.ordered.allSatisfy({ Data(base64Encoded: $0.key)?.count == 16 }) else { throw AirError.invalidKeys }
        return value
    }
}

@MainActor
protocol KeyStoring {
    func load(for id: UUID) throws -> DeviceKeys
    func save(_ keys: DeviceKeys, for id: UUID) throws
    func remove(for id: UUID) throws
}

struct KeychainStore: KeyStoring {
    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "AirHaptics.device-keys",
         kSecAttrAccount as String: id.uuidString]
    }

    func load(for id: UUID) throws -> DeviceKeys {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { throw AirError.missingKeys }
        if status == errSecInteractionNotAllowed { throw AirError.lockedKeys }
        guard status == errSecSuccess, let data = result as? Data else { throw AirError.storage }
        return try DeviceKeys.decode(data)
    }

    func save(_ keys: DeviceKeys, for id: UUID) throws {
        let base = query(id)
        let data = try JSONEncoder().encode(keys)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let add = base.merging(attributes) { _, new in new }
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw AirError.storage }
        } else if status != errSecSuccess { throw AirError.storage }
    }

    func remove(for id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AirError.storage }
    }
}

@MainActor
final class MockKeyStore: KeyStoring {
    var stored: [UUID: DeviceKeys] = [:]
    func load(for id: UUID) throws -> DeviceKeys {
        guard let keys = stored[id] else { throw AirError.missingKeys }
        return keys
    }
    func save(_ keys: DeviceKeys, for id: UUID) throws { stored[id] = keys }
    func remove(for id: UUID) throws { stored.removeValue(forKey: id) }
}
