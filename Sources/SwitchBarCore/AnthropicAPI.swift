import Foundation

public enum AnthropicAPIError: Error, Equatable {
    /// Pausa solicitada por Anthropic. `retryAfter` procede de la cabecera
    /// estándar y evita insistir antes de tiempo.
    case rateLimited(retryAfter: TimeInterval?)
    /// El refresh token fue revocado o rotado por otro cliente: la cuenta
    /// necesita un login por navegador.
    case invalidGrant
    case httpError(Int)
    case malformedResponse
}

/// Sin esto, cualquier fallo del servidor llegaba a la interfaz convertido en
/// un «no se pudo completar la operación» que no dice nada: el usuario no
/// podía distinguir un límite de peticiones (esperar) de un código caducado
/// (repetir el login).
extension AnthropicAPIError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .rateLimited:
            L10n.tr("api.error.rate_limited")
        case .invalidGrant:
            L10n.tr("api.error.invalid_grant")
        case .httpError(let code):
            L10n.tr("api.error.http", code)
        case .malformedResponse:
            L10n.tr("api.error.malformed_response")
        }
    }
}

/// Tokens devueltos por el endpoint OAuth al renovar una sesión.
public struct RefreshedTokens: Sendable, Equatable {
    public var accessToken: String
    /// Anthropic rota el refresh token en cada renovación; si falta en la
    /// respuesta se conserva el anterior.
    public var refreshToken: String?
    /// Vigencia del access token en segundos.
    public var expiresIn: TimeInterval?
    /// Vigencia del refresh token en segundos, cuando el servidor la indica.
    public var refreshTokenExpiresIn: TimeInterval? = nil
    /// Organización para la que se emitió el token, si el canje la incluye.
    public var organizationUuid: String? = nil
}

/// Cliente del uso y de la renovación de sesiones de perfiles inactivos.
///
/// SwitchBar no canjea códigos de autorización: `claude auth login
/// --claudeai` y `/login` siguen siendo los dueños del alta. La renovación
/// solo se aplica a cuentas cuyo perfil vive en el almacén privado y que no
/// son la sesión activa de Claude Code, de modo que ninguna terminal abierta
/// puede quedar invalidada por una rotación en segundo plano.
public final class AnthropicAPI: Sendable {
    /// Identidad propia de SwitchBar. Antes se enviaba la del CLI oficial
    /// (`claude-code/…`); Anthropic responde 429 a ese identificador en el
    /// endpoint de tokens, así que la suplantación había dejado de funcionar
    /// además de no ser honesta. Con el identificador propio la petición se
    /// atiende con normalidad.
    static let userAgent = "SwitchBar/\(AnthropicAPI.appVersion) (macOS)"

    /// Versión declarada en el bundle; `desconocida` en pruebas, donde no hay
    /// Info.plist que consultar.
    static let appVersion: String = Bundle.main.object(
        forInfoDictionaryKey: "CFBundleShortVersionString"
    ) as? String ?? "0"
    /// `cedar_ember=1` añade a la respuesta los restablecimientos de límite
    /// de la cuenta (ver `LimitResets`) sin gastar otra petición, y
    /// `skip_spend=1` omite el gasto de uso extra, que la app no usa. Son los
    /// mismos parámetros con los que Claude Code lee ese bloque.
    static let usageEndpoint = URL(
        string: "https://api.anthropic.com/api/oauth/usage?cedar_ember=1&skip_spend=1"
    )!
    /// Mismo endpoint y client_id públicos que emplea el propio Claude Code.
    /// El anterior (`console.anthropic.com`) dejó de existir: ahora responde
    /// 404 y ni el canje del código ni la renovación llegaban a tramitarse.
    static let tokenEndpoint = URL(
        string: "https://platform.claude.com/v1/oauth/token"
    )!
    static let oauthClientId = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    static let profileEndpoint = URL(
        string: "https://api.anthropic.com/api/oauth/profile"
    )!

    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? Self.defaultSession()
    }

    /// Sesión con plazos cortos. La sesión compartida espera hasta 60 s por
    /// petición y siete días por recurso: una consulta atascada bloqueaba de
    /// hecho el sondeo de las demás cuentas. Este endpoint responde en
    /// milisegundos, así que más de veinte segundos ya es un fallo.
    private static func defaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }

    public func fetchUsage(accessToken: String) async throws -> UsageSnapshot {
        var request = URLRequest(url: Self.usageEndpoint)
        request.httpMethod = "GET"
        request.setValue(
            "Bearer \(accessToken)",
            forHTTPHeaderField: "Authorization"
        )
        request.setValue(
            "oauth-2025-04-20",
            forHTTPHeaderField: "anthropic-beta"
        )
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AnthropicAPIError.malformedResponse
        }
        switch http.statusCode {
        case 200:
            return try UsageSnapshot.parse(data, fetchedAt: Date())
        case 429:
            throw AnthropicAPIError.rateLimited(
                retryAfter: Self.retryAfter(from: http)
            )
        default:
            throw AnthropicAPIError.httpError(http.statusCode)
        }
    }

    /// Canjea el código de autorización por credenciales (`grant_type=
    /// authorization_code`). Cierra el flujo PKCE iniciado en el navegador.
    public func exchangeAuthorizationCode(
        _ code: String,
        verifier: String,
        state: String
    ) async throws -> RefreshedTokens {
        try await token(body: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": OAuthLoginFlow.redirectURI,
            "client_id": Self.oauthClientId,
            "code_verifier": verifier,
            "state": state
        ])
    }

    /// Renueva un access token caducado con el flujo estándar
    /// `grant_type=refresh_token`, idéntico al que ejecuta Claude Code.
    public func refreshAccessToken(
        refreshToken: String
    ) async throws -> RefreshedTokens {
        try await token(body: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": Self.oauthClientId
        ])
    }

    /// Petición al endpoint de tokens, común al canje y a la renovación.
    private func token(body: [String: Any]) async throws -> RefreshedTokens {
        var request = URLRequest(url: Self.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body,
            options: [.sortedKeys]
        )
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AnthropicAPIError.malformedResponse
        }
        switch http.statusCode {
        case 200:
            guard let dict = try? JSONSerialization.jsonObject(
                with: data
            ) as? [String: Any],
            let accessToken = dict["access_token"] as? String else {
                throw AnthropicAPIError.malformedResponse
            }
            return RefreshedTokens(
                accessToken: accessToken,
                refreshToken: dict["refresh_token"] as? String,
                expiresIn: (dict["expires_in"] as? NSNumber)?.doubleValue,
                refreshTokenExpiresIn:
                    (dict["refresh_token_expires_in"] as? NSNumber)?.doubleValue,
                organizationUuid:
                    (dict["organization"] as? [String: Any])?["uuid"] as? String
            )
        case 400, 401, 403:
            Diagnostics.usage.log(
                "token \(http.statusCode, privacy: .public): \(Self.errorSummary(data), privacy: .public)"
            )
            throw AnthropicAPIError.invalidGrant
        case 429:
            // El motivo que da el servidor decide qué se puede hacer: una
            // limitación de verdad se espera, pero un rechazo del propio
            // refresh token no se arregla esperando. El cuerpo de un error
            // no contiene credenciales.
            Diagnostics.usage.log(
                "renovación rechazada 429: \(Self.errorSummary(data), privacy: .public)"
            )
            throw AnthropicAPIError.rateLimited(
                retryAfter: Self.retryAfter(from: http)
            )
        default:
            throw AnthropicAPIError.httpError(http.statusCode)
        }
    }

    /// Resumen legible del error devuelto por el servidor, acotado para que
    /// una respuesta larga no inunde el registro.
    static func errorSummary(_ data: Data) -> String {
        guard let text = String(data: data, encoding: .utf8),
              !text.isEmpty else {
            return "sin cuerpo"
        }
        return String(text.prefix(300))
    }

    /// Identidad de la cuenta recién autorizada.
    ///
    /// La forma de la respuesta no está documentada, así que se aceptan las
    /// dos convenciones habituales (anidada con snake_case y plana con
    /// camelCase) y se conserva todo lo que se reconozca. Si faltan el
    /// identificador o el correo se informa como respuesta ilegible: sin
    /// ellos no se puede crear un perfil.
    public func fetchProfile(accessToken: String) async throws -> AccountIdentity {
        try Self.identity(fromProfile: try await profileData(accessToken: accessToken))
    }

    /// De quién es una sesión según el servidor, con el estado y el alta de
    /// su suscripción, en una sola petición. La suscripción es `nil` si la
    /// respuesta no la trae (Anthropic no da la fecha del próximo cobro: ver
    /// `SubscriptionResolver`).
    public func fetchAccount(
        accessToken: String
    ) async throws -> (identity: AccountIdentity, subscription: ClaudeSubscriptionInfo?) {
        let data = try await profileData(accessToken: accessToken)
        return (
            try Self.identity(fromProfile: data),
            ClaudeSubscriptionInfo.parse(profile: data, fetchedAt: Date())
        )
    }

    private func profileData(accessToken: String) async throws -> Data {
        var request = URLRequest(url: Self.profileEndpoint)
        request.httpMethod = "GET"
        request.setValue(
            "Bearer \(accessToken)",
            forHTTPHeaderField: "Authorization"
        )
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AnthropicAPIError.malformedResponse
        }
        switch http.statusCode {
        case 200:
            return data
        case 401, 403:
            throw AnthropicAPIError.invalidGrant
        case 429:
            throw AnthropicAPIError.rateLimited(
                retryAfter: Self.retryAfter(from: http)
            )
        default:
            throw AnthropicAPIError.httpError(http.statusCode)
        }
    }

    static func identity(fromProfile data: Data) throws -> AccountIdentity {
        guard let root = try? JSONSerialization.jsonObject(
            with: data
        ) as? [String: Any] else {
            throw AnthropicAPIError.malformedResponse
        }
        let account = root["account"] as? [String: Any] ?? root
        let organization = root["organization"] as? [String: Any] ?? [:]

        func string(_ dict: [String: Any], _ keys: [String]) -> String? {
            for key in keys {
                if let value = dict[key] as? String, !value.isEmpty {
                    return value
                }
            }
            return nil
        }

        guard let uuid = string(account, ["uuid", "accountUuid", "account_uuid", "id"]),
              let email = string(account, ["email_address", "emailAddress", "email"]) else {
            throw AnthropicAPIError.malformedResponse
        }

        // El bloque se escribe con las mismas claves que usa Claude Code en
        // ~/.claude.json, para que su sesión lo entienda al cambiar de cuenta.
        var block: [String: Any] = [
            "accountUuid": uuid,
            "emailAddress": email
        ]
        if let name = string(account, ["display_name", "displayName", "full_name", "name"]) {
            block["displayName"] = name
        }
        if let organizationUuid = string(organization, ["uuid", "organizationUuid", "id"]) {
            block["organizationUuid"] = organizationUuid
        }
        if let organizationName = string(organization, ["name", "organizationName"]) {
            block["organizationName"] = organizationName
        }
        if let organizationType = string(organization, ["organization_type", "organizationType"]) {
            block["organizationType"] = organizationType
        }
        // Separa Max de Ultra, que el servidor llama `claude_max` por igual.
        if let tier = string(organization, ["rate_limit_tier", "organizationRateLimitTier"]) {
            block["organizationRateLimitTier"] = tier
        }
        if let role = string(organization, ["role", "organizationRole"]) {
            block["organizationRole"] = role
        }
        if let billing = string(account, ["billing_type", "billingType"])
            ?? string(organization, ["billing_type", "billingType"]) {
            block["billingType"] = billing
        }
        if let seat = string(account, ["seat_tier", "seatTier"])
            ?? string(organization, ["seat_tier", "seatTier"]) {
            block["seatTier"] = seat
        }
        // Claude Code también la guarda: con ella se estima la renovación.
        if let created = string(organization, ["subscription_created_at", "subscriptionCreatedAt"]) {
            block["subscriptionCreatedAt"] = created
        }
        let json = try JSONSerialization.data(
            withJSONObject: block,
            options: [.sortedKeys]
        )
        return try AccountIdentity(oauthAccountJSON: json)
    }

    private static func retryAfter(
        from response: HTTPURLResponse
    ) -> TimeInterval? {
        guard let raw = response.value(
            forHTTPHeaderField: "Retry-After"
        )?.trimmingCharacters(in: .whitespacesAndNewlines),
        !raw.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(raw), seconds.isFinite {
            return max(0, seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        guard let date = formatter.date(from: raw) else { return nil }
        return max(0, date.timeIntervalSinceNow)
    }
}
