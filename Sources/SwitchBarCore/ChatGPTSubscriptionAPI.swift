import Foundation

/// Sesión de ChatGPT con la que Codex está conectado en este Mac.
///
/// Solo se usa, si el usuario lo activa, para preguntar a OpenAI cuándo se
/// renueva su suscripción. Nunca se guarda, se renueva ni se envía a otro
/// sitio: cuando caduca se espera a que Codex la renueve al usarse.
public struct CodexSession: Sendable, Equatable {
    public var accessToken: String
    public var accountID: String?
    public var expiresAt: Date?

    public init(accessToken: String, accountID: String?, expiresAt: Date?) {
        self.accessToken = accessToken
        self.accountID = accountID
        self.expiresAt = expiresAt
    }

    /// Lee `auth.json` de Codex. `nil` sin sesión de ChatGPT (p. ej. con
    /// una clave de API).
    public static func current(home: URL = CodexUsage.defaultHome) -> CodexSession? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("auth.json")) else { return nil }
        return parse(authJSON: data)
    }

    static func parse(authJSON data: Data) -> CodexSession? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String, !access.isEmpty else { return nil }
        let accountID = (tokens["account_id"] as? String)
            ?? (tokens["id_token"] as? String).flatMap { CodexAccount.fromIDToken($0)?.accountID }
        return CodexSession(accessToken: access, accountID: accountID, expiresAt: expiry(of: access))
    }

    /// Caducidad (`exp`) de un JWT, sin verificar su firma: solo sirve para
    /// no enviar un token que ya no vale.
    static func expiry(of token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = (claims["exp"] as? NSNumber)?.doubleValue else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    public func isExpired(now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return now.addingTimeInterval(60) >= expiresAt
    }
}

public enum ChatGPTSubscriptionError: Error, Equatable {
    /// El token ya no vale: Codex lo renovará la próxima vez que se use.
    case unauthorized
    case rateLimited
    case httpError(Int)
    case malformedResponse
}

/// Consulta de solo lectura de la suscripción de ChatGPT.
public final class ChatGPTSubscriptionAPI: Sendable {
    static let endpoint = URL(string: "https://chatgpt.com/backend-api/accounts/check/v4-2023-04-27")!

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    public func fetch(with codex: CodexSession) async throws -> ChatGPTSubscriptionInfo {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(codex.accessToken)", forHTTPHeaderField: "Authorization")
        if let accountID = codex.accountID {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        request.setValue(AnthropicAPI.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatGPTSubscriptionError.malformedResponse }
        switch http.statusCode {
        case 200:
            guard let info = ChatGPTSubscriptionInfo.parse(
                accountsCheck: data, accountID: codex.accountID, fetchedAt: Date()
            ) else { throw ChatGPTSubscriptionError.malformedResponse }
            return info
        case 401, 403:
            throw ChatGPTSubscriptionError.unauthorized
        case 429:
            throw ChatGPTSubscriptionError.rateLimited
        default:
            throw ChatGPTSubscriptionError.httpError(http.statusCode)
        }
    }
}
