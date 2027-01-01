import Foundation
import Security

enum AutofillConstants {
  static let appGroup = "group.com.example.vaultly"
  static let keychainService = "com.example.vaultly.autofill"
  static let keychainAccount = "payload_key"
  static let keychainGroupInfoKey = "VaultlyKeychainAccessGroup"
  static let indexFileName = "autofill_index.json"
  static let payloadFileName = "autofill_payload.json"
}

struct AutofillIndex: Codable {
  let version: Int
  let entries: [AutofillIndexEntry]
}

struct AutofillIndexEntry: Codable {
  let id: String
  let title: String
  let username: String
  let domain: String
}

struct AutofillPayloadEnvelope: Codable {
  let version: Int
  let nonce: String
  let ciphertext: String
  let tag: String
}

struct AutofillPasswordsPayload: Codable {
  let version: Int
  let passwords: [String: String]
}

enum AutofillStorageError: LocalizedError {
  case appGroupUnavailable
  case keychain(OSStatus)
  case invalidKeyData

  var errorDescription: String? {
    switch self {
    case .appGroupUnavailable:
      return "App Group 不可用，请检查签名与 Entitlements 配置"
    case .keychain(let status):
      return "Keychain 操作失败（\(status)）"
    case .invalidKeyData:
      return "自动填充密钥长度异常"
    }
  }
}

enum AutofillSharedStorage {
  static func containerURL() -> URL? {
    FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: AutofillConstants.appGroup
    )
  }

  static func fileURL(_ fileName: String) -> URL? {
    containerURL()?.appendingPathComponent(fileName)
  }

  static func writeFile(_ data: Data, fileName: String) throws {
    guard let url = fileURL(fileName) else {
      throw AutofillStorageError.appGroupUnavailable
    }
    try data.write(
      to: url,
      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    )
  }

  static func readFile(_ fileName: String) -> Data? {
    guard let url = fileURL(fileName) else { return nil }
    return try? Data(contentsOf: url)
  }

  static func deleteFile(_ fileName: String) {
    guard let url = fileURL(fileName) else { return }
    try? FileManager.default.removeItem(at: url)
  }

  static func keychainAccessGroup() -> String? {
    guard
      let raw = Bundle.main.object(
        forInfoDictionaryKey: AutofillConstants.keychainGroupInfoKey
      ) as? String
    else {
      return nil
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed.contains("$(") {
      return nil
    }
    return trimmed
  }

  static func keychainBaseQuery() -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: AutofillConstants.keychainService,
      kSecAttrAccount as String: AutofillConstants.keychainAccount,
    ]
    if let group = keychainAccessGroup() {
      query[kSecAttrAccessGroup as String] = group
    }
    return query
  }

  static func loadPayloadKey() throws -> Data? {
    var query = keychainBaseQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess else {
      throw AutofillStorageError.keychain(status)
    }
    guard let data = item as? Data, data.count == 32 else {
      throw AutofillStorageError.invalidKeyData
    }
    return data
  }

  static func loadOrCreatePayloadKey() throws -> Data {
    if let existing = try loadPayloadKey() {
      return existing
    }

    var bytes = [UInt8](repeating: 0, count: 32)
    let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    guard randomStatus == errSecSuccess else {
      throw AutofillStorageError.keychain(randomStatus)
    }
    let data = Data(bytes)

    var query = keychainBaseQuery()
    query[kSecValueData as String] = data
    query[kSecAttrAccessible as String] =
      kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let addStatus = SecItemAdd(query as CFDictionary, nil)
    if addStatus == errSecDuplicateItem, let existing = try loadPayloadKey() {
      return existing
    }
    guard addStatus == errSecSuccess else {
      throw AutofillStorageError.keychain(addStatus)
    }
    return data
  }

  static func deletePayloadKey() {
    let query = keychainBaseQuery()
    SecItemDelete(query as CFDictionary)
  }
}
