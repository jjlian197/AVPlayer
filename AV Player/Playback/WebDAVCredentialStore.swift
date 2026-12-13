import Foundation
import Security

enum WebDAVCredentialStore {
    private static var service: String {
        "\(Bundle.main.bundleIdentifier ?? "com.avplayer.spatialwall").webdav"
    }

    static func save(password: String, for source: WebDAVSource) throws {
        guard let passwordData = password.data(using: .utf8) else {
            throw WebDAVError.keychainEncodingFailed
        }

        let query = baseQuery(for: source)
        let matchingStatus = SecItemCopyMatching(query as CFDictionary, nil)

        switch matchingStatus {
        case errSecSuccess:
            let updateStatus = SecItemUpdate(
                query as CFDictionary,
                [kSecValueData as String: passwordData] as CFDictionary
            )
            guard updateStatus == errSecSuccess else {
                throw WebDAVError.keychainSaveFailed(updateStatus)
            }
        case errSecItemNotFound:
            var addQuery = query
            addQuery[kSecValueData as String] = passwordData
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw WebDAVError.keychainSaveFailed(addStatus)
            }
        default:
            throw WebDAVError.keychainReadFailed(matchingStatus)
        }
    }

    static func loadPassword(for source: WebDAVSource) throws -> String? {
        var query = baseQuery(for: source)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var matchingResult: AnyObject?
        let matchingStatus = SecItemCopyMatching(query as CFDictionary, &matchingResult)

        switch matchingStatus {
        case errSecSuccess:
            guard let passwordData = matchingResult as? Data,
                  let password = String(data: passwordData, encoding: .utf8) else {
                throw WebDAVError.keychainEncodingFailed
            }
            return password
        case errSecItemNotFound:
            return nil
        default:
            throw WebDAVError.keychainReadFailed(matchingStatus)
        }
    }

    static func delete(for source: WebDAVSource) throws {
        let status = SecItemDelete(baseQuery(for: source) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw WebDAVError.keychainDeleteFailed(status)
        }
    }

    private static func baseQuery(for source: WebDAVSource) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(source.id.uuidString):\(source.username)"
        ]
    }
}
