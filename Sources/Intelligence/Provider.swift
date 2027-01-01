import Foundation
import Security

public enum GatewayError: LocalizedError, Equatable {
    case disabled, endpoint, credential, permission, limit, unavailable, invalidResponse
    case rejected(Int)

    public var errorDescription: String? {
        switch self {
        case .disabled: "AI is disabled."
        case .endpoint: "Check the model and endpoint. Use HTTPS or a local loopback address."
        case .credential: "Check the API key and Keychain access for this endpoint."
        case .permission: "This text is outside the authorized scope. Authorize it again."
        case .limit: "The request or response exceeds the size limit."
        case .unavailable: "Could not reach the configured provider."
        case .invalidResponse: "The provider returned an invalid or incomplete response."
        case .rejected(let code): "The provider rejected the request (HTTP \(code))."
        }
    }
}

public struct Provider: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case disabled, local, remote }
    public var mode: Mode
    public var endpoint: String
    public var model: String

    public init(mode: Mode, endpoint: String, model: String) {
        self.mode = mode
        self.endpoint = endpoint
        self.model = model
    }

    // https://api-docs.deepseek.com/quick_start/pricing verified 2027-01-02.
    public static let deepSeek = Provider(mode: .remote,
        endpoint: "https://api.deepseek.com/chat/completions", model: "deepseek-flash")

    func checkedURL() throws -> URL {
        guard mode != .disabled else { throw GatewayError.disabled }
        guard !model.isEmpty, model.utf8.count <= 128,
              model.utf8.allSatisfy({ (33...126).contains($0) }),
              endpoint.utf8.count <= 1024,
              endpoint.utf8.allSatisfy({ (33...126).contains($0) }),
              !endpoint.contains("%"), !endpoint.contains("\\"),
              let components = URLComponents(string: endpoint), let url = components.url,
              url.absoluteString == endpoint, let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil,
              components.fragment == nil, components.query == nil,
              (1...65535).contains(components.port ?? 443),
              !components.path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." })
        else { throw GatewayError.endpoint }
        let loopback = ["127.0.0.1", "[::1]"].contains(host)
        switch mode {
        case .disabled: throw GatewayError.disabled
        case .local:
            guard loopback, components.scheme == "http" || components.scheme == "https"
            else { throw GatewayError.endpoint }
        case .remote:
            guard components.scheme == "https", !loopback, host != "localhost",
                  !host.hasSuffix(".localhost") else { throw GatewayError.endpoint }
        }
        return url
    }
}

public struct Input: Sendable {
    public let id: String
    public let session: String
    public let thought: Bool
    public let text: String

    public init(id: String, session: String, thought: Bool, text: String) {
        self.id = id
        self.session = session
        self.thought = thought
        self.text = text
    }
}

// Use the complete endpoint, including any path prefix, for the Keychain account.
enum Credentials {
    private static func query(_ endpoint: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.soundlens.provider.v1",
         kSecAttrAccount as String: endpoint,
         kSecAttrSynchronizable as String: false]
    }

    static func load(_ endpoint: String) throws -> String? {
        var q = query(endpoint)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else { throw GatewayError.credential }
        try validate(key)
        return key
    }

    static func validate(_ key: String) throws {
        guard (1...4096).contains(key.utf8.count),
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw GatewayError.credential }
    }

    static func remove(_ endpoint: String) throws {
        let status = SecItemDelete(query(endpoint) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GatewayError.credential }
    }

    static func save(_ key: String, endpoint: String) throws {
        try validate(key)
        let q = query(endpoint)
        let values = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(q as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return }
        var item = q
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard status == errSecItemNotFound, SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        else { throw GatewayError.credential }
    }
}
