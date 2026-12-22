import CryptoKit
import Foundation
import Security

struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

/// Talks to one inbeat server: ours or the user's own.
struct API {
    let server: URL
    var token: String?

    struct Info: Decodable { let name: String; let google: Bool }
    struct Me: Decodable { let email: String?; let allowSend: Bool; let syncedAt: Double? }
    struct Agent: Decodable, Identifiable {
        let id: String
        let name: String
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
    /// The hosted server. Change this in a fork.
    static let cloud = URL(string: "https://api.inbeat.app")!
    static let source = URL(string: "https://github.com/tariqp/inbeat")!
    /// About the hosted server; whoever runs another one answers for it.
    static let privacy = URL(string: "https://inbeat.app/privacy")!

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
    static func base64url(_ data: some DataProtocol) -> String {
        Data(data).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func verifier() -> String { base64url(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }
    static func challenge(_ verifier: String) -> String { base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }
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
