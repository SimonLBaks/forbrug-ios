import Foundation
import Security

struct Connection: Codable {
    let origin: URL
    let token: String
    // Nil identifies the original, unlocked-only Keychain record on upgrade.
    var automatic: Bool?
    var pairing: UUID?

    // An optional address can be supplied locally before signing. Tokens only live in Keychain.
    static var setupURL: URL? {
        guard let file = Bundle.main.url(forResource: "Connector", withExtension: "plist"),
              let data = try? Data(contentsOf: file),
              let values = try? PropertyListDecoder().decode([String: String].self, from: data),
              let address = values["origin"] else { return nil }
        return validatedURL(address)
    }

    static func validatedURL(_ address: String) -> URL? {
        guard let parts = URLComponents(string: address), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, ["", "/"].contains(parts.path) else { return nil }
        return parts.url
    }

    init(address: String, token: String) throws {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.validatedURL(address), token.count >= 40, token.count <= 100,
              token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) })
        else { throw ConnectionError.setup }
        self.origin = url
        self.token = token
        automatic = true
        pairing = UUID()
    }

    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Forbrug",
        kSecAttrAccount as String: "private-connector"
    ]

    static func read() throws -> Connection? {
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data else { throw ConnectionError.keychain }
        return try JSONDecoder().decode(Connection.self, from: bytes)
    }

    func save() throws {
        var properties: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
                                         kSecAttrAccessible as String: automatic == true ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly : kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = SecItemUpdate(Self.key as CFDictionary, properties as CFDictionary)
        if result == errSecItemNotFound {
            properties.merge(Self.key) { old, _ in old }
            guard SecItemAdd(properties as CFDictionary, nil) == errSecSuccess else { throw ConnectionError.keychain }
        } else if result != errSecSuccess { throw ConnectionError.keychain }
    }

    static func remove() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ConnectionError.keychain }
    }
}

enum ConnectionError: LocalizedError {
    case setup, keychain, needsConsent, invalidResponse, denied, unavailable, limited
    var errorDescription: String? {
        switch self {
        case .setup: return "Enter the private HTTPS address and pairing token from your connector. Never enter your bank login."
        case .keychain: return "Unlock your iPhone and try again. Keychain could not be accessed."
        case .needsConsent: return "Connect your bank and approve access in your browser, then sync again."
        case .invalidResponse: return "The connector returned an unexpected response. Your transactions are unchanged."
        case .denied: return "Check your pairing token and private connector address."
        case .unavailable: return "Couldn’t reach the bank connector. Check your private network and try again."
        case .limited: return "The bank has limited requests. Try again later."
        }
    }
}

private final class BlockRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct BankClient {
    let connection: Connection
    private struct Start: Decodable { let url: URL }
    private struct Closed: Decodable { let disconnected: Bool }

    func authorize() async throws -> URL {
        let result: Start = try await request("connect", "POST")
        guard result.url.scheme == "https", let host = result.url.host?.lowercased(),
              host.hasSuffix(".enablebanking.com") || host == "enablebanking.com",
              result.url.user == nil, result.url.password == nil else { throw ConnectionError.invalidResponse }
        return result.url
    }

    func fetch(background: Bool = false) async throws -> BankBatch {
        let batch: BankBatch = try await request("transactions", "GET", background: background)
        guard batch.accounts > 0, batch.skipped >= 0 else { throw ConnectionError.invalidResponse }
        return batch
    }

    func disconnect() async throws {
        let result: Closed = try await request("disconnect", "POST")
        guard result.disconnected else { throw ConnectionError.invalidResponse }
    }

    private func request<T: Decodable>(_ path: String, _ method: String, background: Bool = false) async throws -> T {
        var request = URLRequest(url: connection.origin.appendingPathComponent(path))
        request.timeoutInterval = background ? 20 : 90
        request.httpMethod = method
        request.setValue("Bearer " + connection.token, forHTTPHeaderField: "Authorization")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = background ? 23 : 100
        config.urlCache = nil
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: BlockRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let reply: (Data, URLResponse)
        do { reply = try await session.data(for: request) }
        catch { try Task.checkCancellation(); throw ConnectionError.unavailable }
        guard let response = reply.1 as? HTTPURLResponse else { throw ConnectionError.invalidResponse }
        switch response.statusCode {
        case 200: break
        case 401, 403: throw ConnectionError.denied
        case 409: throw ConnectionError.needsConsent
        case 429: throw ConnectionError.limited
        default: throw ConnectionError.unavailable
        }
        guard reply.0.count < 25_000_000, let result = try? JSONDecoder().decode(T.self, from: reply.0)
        else { throw ConnectionError.invalidResponse }
        return result
    }
}
