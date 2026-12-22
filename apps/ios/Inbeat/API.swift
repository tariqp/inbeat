import CryptoKit
import Foundation
import Security

struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

/// Talks to the inbeat server the user chose.
struct API {
    /// Nil until the user has entered one.
    let server: URL?
    var token: String?

    struct Info: Decodable { let name: String }
    struct Me: Decodable {
        let email: String?
        let allowSend: Bool
        let syncedAt: Double?
        /// Missing on servers from before consent was recorded.
        let consented: Bool?
    }
    struct Agent: Decodable, Identifiable {
        let id: String
        let name: String
        /// Which logo to show; nil for an agent the server does not know.
        let brand: String?
        let canSend: Bool
        let lastAction: String?
        let lastUsedAt: Double?
    }
    struct Token: Decodable { let token: String }
    struct Challenge: Decodable { let challenge: String }
    struct PairCode: Decodable { let code: String }

    func get<T: Decodable>(_ path: String) async throws -> T { try decode(await send("GET", path, nil)) }
    func post<T: Decodable>(_ path: String, _ body: some Encodable = [String: String]()) async throws -> T {
        try decode(await send("POST", path, JSONEncoder().encode(body)))
    }
    func call(_ method: String, _ path: String, _ body: some Encodable = [String: String]()) async throws {
        _ = try await send(method, path, JSONEncoder().encode(body))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private func send(_ method: String, _ path: String, _ body: Data?) async throws -> Data {
        guard let server else { throw APIError(status: 0, message: "Enter the address of your server first.") }
        var request = URLRequest(url: server.appending(path: "api/" + path), timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError(status: status, message: message ?? "The server answered with an error (\(status)).")
        }
        return data
    }
}

enum Server {
    /// The default in versions before 0.4, which did not save it.
    static let former = URL(string: "https://api.inbeat.app")!
    static let privacy = URL(string: "https://inbeat.app/privacy")!
    static let guide = URL(string: "https://github.com/tariqp/inbeat/blob/main/docs/self-hosting.md")!

    /// "health.example.com/" → "https://health.example.com". The sign-in is tied to this exact address.
    static func parse(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), let scheme = parts.scheme, ["https", "http"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        // Health data only leaves the local network encrypted.
        if scheme == "http" && !isLocal(host) { return nil }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        origin.port = parts.port == (scheme == "https" ? 443 : 80) ? nil : parts.port
        return origin.url
    }

    private static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        // Four numbers, so a name such as 10.example.com does not count.
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b))
    }
}

enum Crypto {
    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Keeps the session token. Readable after the first unlock, so background sync works.
enum Keychain {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "inbeat", kSecAttrAccount: "session"]

    static var token: String? {
        get {
            var item: CFTypeRef?
            let search = query.merging([kSecReturnData: true]) { $1 }
            guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            SecItemDelete(query as CFDictionary)
            guard let newValue else { return }
            let item = query.merging([kSecValueData: Data(newValue.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
