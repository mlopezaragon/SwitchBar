import Foundation

// MARK: - Renovación de las suscripciones
//
// Cuándo se vuelve a cobrar cada suscripción, para decidir cuáles conviene
// cancelar una temporada (un viaje, un mes flojo) y cuáles mantener.
//
// - ChatGPT (Codex) da la fecha exacta, si se cancelará y hasta cuándo sigue
//   activa.
// - Anthropic no da la fecha del próximo cobro a una sesión de Claude Code:
//   solo el día de alta de la suscripción y su estado. Se cobra cada mes en
//   el aniversario del alta, salvo que se haya subido de plan, porque una
//   subida reinicia el ciclo ese día. Por eso la fecha de Claude es una
//   estimación hasta que el usuario la confirma.

/// Cada cuánto se cobra una suscripción.
public enum BillingPeriod: String, Codable, Sendable, CaseIterable {
    case monthly
    case yearly

    /// `monthly`, `month`, `annual`, `yearly`… tal como los escriba el
    /// servidor. Un valor desconocido no se asimila a ninguno.
    public init?(serverValue: String?) {
        switch serverValue?.lowercased() {
        case "monthly", "month", "1_month": self = .monthly
        case "yearly", "year", "annual", "annually", "12_month": self = .yearly
        default: return nil
        }
    }

    var months: Int { self == .monthly ? 1 : 12 }
}

public enum RenewalSchedule {
    /// Calendario de los cobros: gregoriano y en UTC, como los de Stripe.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    /// Primer cobro posterior a `now` de un calendario que empieza en
    /// `anchor`. Los meses se cuentan siempre desde el ancla, no desde el
    /// cobro anterior: un alta el día 31 se cobra el 28 de febrero y vuelve
    /// al 31 en marzo, como hace Stripe.
    public static func next(anchor: Date, period: BillingPeriod, after now: Date) -> Date {
        guard anchor <= now else { return anchor }
        let elapsed = calendar.dateComponents([.month], from: anchor, to: now).month ?? 0
        var step = max(0, elapsed / period.months)
        while true {
            if let date = calendar.date(byAdding: .month, value: step * period.months, to: anchor),
               date > now {
                return date
            }
            step += 1
        }
    }
}

// MARK: - Lo que dice cada servidor

/// Suscripción de una organización de Claude, según `GET /api/oauth/profile`.
public struct ClaudeSubscriptionInfo: Codable, Equatable, Sendable {
    /// `subscription_status` (`active`…). `nil` si el servidor no lo dio.
    public var status: String?
    /// `subscription_created_at`: alta de la suscripción.
    public var createdAt: Date?
    /// `stripe_subscription`, `apple_subscription`…
    public var billingType: String?
    /// Momento de la lectura. Un dato sacado de `~/.claude.json` lleva
    /// `distantPast` para que se vuelva a pedir al servidor.
    public var fetchedAt: Date

    public init(status: String?, createdAt: Date?, billingType: String?, fetchedAt: Date) {
        self.status = status
        self.createdAt = createdAt
        self.billingType = billingType
        self.fetchedAt = fetchedAt
    }

    /// Interpreta la respuesta del perfil. Acepta, como la identidad, la
    /// forma anidada con snake_case y la plana con camelCase.
    public static func parse(profile data: Data, fetchedAt: Date) -> ClaudeSubscriptionInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let organization = root["organization"] as? [String: Any] ?? root
        let account = root["account"] as? [String: Any] ?? [:]
        func string(_ keys: [String]) -> String? {
            for dict in [organization, account] {
                for key in keys {
                    if let value = dict[key] as? String, !value.isEmpty { return value }
                }
            }
            return nil
        }
        let info = ClaudeSubscriptionInfo(
            status: string(["subscription_status", "subscriptionStatus"]),
            createdAt: string(["subscription_created_at", "subscriptionCreatedAt"]).flatMap(ISO8601.parse),
            billingType: string(["billing_type", "billingType"]),
            fetchedAt: fetchedAt
        )
        guard info.status != nil || info.createdAt != nil else { return nil }
        return info
    }

    /// El bloque `oauthAccount` que Claude Code guarda en `~/.claude.json`
    /// trae el alta (`subscriptionCreatedAt`) pero no el estado. Sirve para
    /// enseñar una fecha estimada desde el primer momento.
    public static func fromIdentity(_ json: Data) -> ClaudeSubscriptionInfo? {
        guard let dict = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let created = (dict["subscriptionCreatedAt"] as? String).flatMap(ISO8601.parse) else {
            return nil
        }
        return ClaudeSubscriptionInfo(
            status: nil,
            createdAt: created,
            billingType: dict["billingType"] as? String,
            fetchedAt: .distantPast
        )
    }

    /// Estados de Stripe de una suscripción que ya no da servicio.
    public var hasEnded: Bool {
        guard let status = status?.lowercased() else { return false }
        return ["canceled", "cancelled", "inactive", "expired", "ended", "incomplete_expired"].contains(status)
    }

    /// Cobro fallido: sigue activa mientras Stripe reintenta el pago.
    public var hasPaymentIssue: Bool {
        guard let status = status?.lowercased() else { return false }
        return ["past_due", "unpaid", "incomplete"].contains(status)
    }
}

/// Suscripción de ChatGPT, según `GET /backend-api/accounts/check`.
public struct ChatGPTSubscriptionInfo: Codable, Equatable, Sendable {
    public var accountID: String
    /// `plus`, `pro`, `prolite`…
    public var plan: String?
    public var hasActiveSubscription: Bool
    public var renewsAt: Date?
    /// Fin del periodo pagado.
    public var expiresAt: Date?
    /// Fecha en que termina una suscripción ya cancelada.
    public var cancelsAt: Date?
    public var willRenew: Bool?
    public var billingPeriod: BillingPeriod?
    public var fetchedAt: Date

    public init(accountID: String, plan: String?, hasActiveSubscription: Bool, renewsAt: Date?,
                expiresAt: Date?, cancelsAt: Date?, willRenew: Bool?, billingPeriod: BillingPeriod?,
                fetchedAt: Date) {
        self.accountID = accountID
        self.plan = plan
        self.hasActiveSubscription = hasActiveSubscription
        self.renewsAt = renewsAt
        self.expiresAt = expiresAt
        self.cancelsAt = cancelsAt
        self.willRenew = willRenew
        self.billingPeriod = billingPeriod
        self.fetchedAt = fetchedAt
    }

    /// Toma la cuenta pedida y, si no aparece, la que el servidor marca como
    /// predeterminada. `nil` si la respuesta no trae ninguna con su derecho
    /// de suscripción (`entitlement`).
    public static func parse(accountsCheck data: Data, accountID: String?, fetchedAt: Date) -> ChatGPTSubscriptionInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = root["accounts"] as? [String: Any] else { return nil }
        let entry = accountID.flatMap { accounts[$0] as? [String: Any] }
            ?? accounts["default"] as? [String: Any]
        guard let entry, let entitlement = entry["entitlement"] as? [String: Any] else { return nil }
        let account = entry["account"] as? [String: Any] ?? [:]
        let last = entry["last_active_subscription"] as? [String: Any] ?? [:]
        func date(_ key: String) -> Date? {
            (entitlement[key] as? String).flatMap(ISO8601.parse)
        }
        let id = accountID
            ?? account["account_id"] as? String
            ?? ""
        return ChatGPTSubscriptionInfo(
            accountID: id,
            plan: account["plan_type"] as? String,
            hasActiveSubscription: entitlement["has_active_subscription"] as? Bool ?? false,
            renewsAt: date("renews_at"),
            expiresAt: date("expires_at"),
            cancelsAt: date("cancels_at"),
            willRenew: last["will_renew"] as? Bool,
            billingPeriod: BillingPeriod(serverValue: entitlement["billing_period"] as? String),
            fetchedAt: fetchedAt
        )
    }
}

// MARK: - Lo que decide el usuario

/// Ajustes del usuario para una suscripción (una organización de Claude o
/// una cuenta de ChatGPT).
public struct SubscriptionSettings: Codable, Equatable, Sendable {
    /// Próxima renovación que el usuario ha leído en la web del servicio. Es
    /// el ancla del calendario a partir de entonces.
    public var confirmedRenewal: Date?
    public var confirmedPeriod: BillingPeriod?
    /// Alta de la suscripción cuando se confirmó la fecha. Si el servidor da
    /// otra, la suscripción es nueva y la confirmación ya no vale.
    public var confirmedForCreatedAt: Date?
    /// Lo que paga al mes (por plaza en Team). `nil`: precio de lista.
    public var monthlyPrice: Double?

    public init(confirmedRenewal: Date? = nil, confirmedPeriod: BillingPeriod? = nil,
                confirmedForCreatedAt: Date? = nil, monthlyPrice: Double? = nil) {
        self.confirmedRenewal = confirmedRenewal
        self.confirmedPeriod = confirmedPeriod
        self.confirmedForCreatedAt = confirmedForCreatedAt
        self.monthlyPrice = monthlyPrice
    }

    public var isEmpty: Bool {
        confirmedRenewal == nil && monthlyPrice == nil
    }
}

/// El usuario ha cancelado una cuenta de Claude (o quitado su plaza de Team)
/// y no se volverá a cobrar.
public struct SubscriptionCancellation: Codable, Equatable, Sendable {
    /// Último día de servicio: la renovación que ya no se cobrará.
    public var activeUntil: Date
    public var markedAt: Date
    /// Alta de la suscripción al cancelar. Si el servidor da otra, el
    /// usuario ha vuelto a suscribirse y la marca ya no vale.
    public var forCreatedAt: Date?

    public init(activeUntil: Date, markedAt: Date, forCreatedAt: Date?) {
        self.activeUntil = activeUntil
        self.markedAt = markedAt
        self.forCreatedAt = forCreatedAt
    }
}

// MARK: - Resultado

/// Situación de una suscripción tal como se enseña.
public struct RenewalState: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Se cobrará en `date`.
        case renews
        /// Cancelada: sigue activa hasta `date` y no se vuelve a cobrar.
        case cancelled
        /// Ya no da servicio (desde `date`, si se sabe).
        case ended
        /// El último cobro falló; Stripe lo reintentará.
        case paymentIssue
    }

    public enum Source: Equatable, Sendable {
        /// El servidor da la fecha exacta (ChatGPT).
        case server
        /// Aniversario del alta: puede fallar si se subió de plan.
        case estimate
        /// Fecha confirmada por el usuario.
        case user
    }

    public var kind: Kind
    public var date: Date?
    public var source: Source
    public var period: BillingPeriod

    public init(kind: Kind, date: Date?, source: Source, period: BillingPeriod = .monthly) {
        self.kind = kind
        self.date = date
        self.source = source
        self.period = period
    }

    public var isEstimate: Bool { source == .estimate }

    /// Antelación con la que Anthropic pide cancelar para que no se cobre el
    /// periodo siguiente.
    public static let cancellationNotice: TimeInterval = 24 * 3600

    /// Último momento para cancelar sin pagar otro periodo.
    public var cancelDeadline: Date? {
        guard kind == .renews || kind == .paymentIssue, let date else { return nil }
        return date.addingTimeInterval(-Self.cancellationNotice)
    }

    /// Ya no da servicio: el cambio automático no debe contar con ella.
    public var hasEnded: Bool { kind == .ended }
}

public enum SubscriptionResolver {
    /// Una suscripción de Claude. `nil` si no se sabe nada de ella.
    public static func claude(
        info: ClaudeSubscriptionInfo?,
        settings: SubscriptionSettings?,
        cancellation: SubscriptionCancellation?,
        now: Date = Date()
    ) -> RenewalState? {
        let createdAt = info?.createdAt
        func stillValid(_ recorded: Date?) -> Bool {
            guard let recorded, let createdAt else { return true }
            return abs(recorded.timeIntervalSince(createdAt)) < 1
        }

        var base: RenewalState?
        if let settings, let anchor = settings.confirmedRenewal, stillValid(settings.confirmedForCreatedAt) {
            let period = settings.confirmedPeriod ?? .monthly
            base = RenewalState(
                kind: .renews,
                date: RenewalSchedule.next(anchor: anchor, period: period, after: now),
                source: .user,
                period: period
            )
        } else if let createdAt {
            base = RenewalState(
                kind: .renews,
                date: RenewalSchedule.next(anchor: createdAt, period: .monthly, after: now),
                source: .estimate
            )
        }

        if info?.hasEnded == true {
            return RenewalState(
                kind: .ended,
                date: cancellation?.activeUntil,
                source: base?.source ?? .estimate,
                period: base?.period ?? .monthly
            )
        }
        if let cancellation, stillValid(cancellation.forCreatedAt) {
            return RenewalState(
                kind: now >= cancellation.activeUntil ? .ended : .cancelled,
                date: cancellation.activeUntil,
                source: base?.source ?? .user,
                period: base?.period ?? .monthly
            )
        }
        guard var base else { return nil }
        if info?.hasPaymentIssue == true { base.kind = .paymentIssue }
        return base
    }

    /// Una suscripción de ChatGPT. La fecha es la del servidor; si el dato
    /// guardado ya se ha quedado atrás, se adelanta al periodo siguiente
    /// como estimación hasta la próxima lectura.
    public static func chatGPT(info: ChatGPTSubscriptionInfo?, now: Date = Date()) -> RenewalState? {
        guard let info else { return nil }
        let period = info.billingPeriod ?? .monthly
        guard info.hasActiveSubscription else {
            return RenewalState(kind: .ended, date: info.expiresAt, source: .server, period: period)
        }
        if info.cancelsAt != nil || info.willRenew == false {
            let until = info.cancelsAt ?? info.expiresAt ?? info.renewsAt
            let ended = until.map { now >= $0 } ?? false
            return RenewalState(kind: ended ? .ended : .cancelled, date: until, source: .server, period: period)
        }
        guard let renewsAt = info.renewsAt ?? info.expiresAt else {
            return RenewalState(kind: .renews, date: nil, source: .server, period: period)
        }
        if renewsAt > now {
            return RenewalState(kind: .renews, date: renewsAt, source: .server, period: period)
        }
        return RenewalState(
            kind: .renews,
            date: RenewalSchedule.next(anchor: renewsAt, period: period, after: now),
            source: .estimate,
            period: period
        )
    }
}

// MARK: - Precios de lista

/// Precio de lista mensual en dólares, sin impuestos, con facturación
/// mensual. Claude: claude.com/pricing (14-12-2026). Las plazas de Team
/// cuestan distinto según su tipo (estándar o prémium) y ChatGPT cambia de
/// planes a menudo: en esos casos no se supone nada y el usuario escribe lo
/// que paga.
public enum ListPrice {
    public static func claude(_ plan: AccountPlan?) -> Double? {
        switch plan {
        case .pro: 20
        case .max: 100
        case .ultra: 200
        default: nil
        }
    }

    public static func chatGPT(_ plan: String?) -> Double? {
        switch plan?.lowercased() {
        case "plus": 20
        case "pro": 200
        default: nil
        }
    }
}

// MARK: - Claves

public enum SubscriptionKey {
    /// Una organización de Claude es una suscripción: las plazas de un Team
    /// comparten fecha; cada cuenta personal tiene su propia organización.
    public static func claude(_ profile: AccountProfile) -> String {
        "claude:\(profile.organizationUuid ?? profile.id)"
    }

    public static func chatGPT(accountID: String) -> String {
        "chatgpt:\(accountID)"
    }
}

// MARK: - Almacén

/// Lo que se recuerda de las suscripciones entre sesiones. No contiene
/// secretos: fechas, estados, precios y las decisiones del usuario.
public struct SubscriptionLedger: Codable, Equatable, Sendable {
    /// Última lectura del perfil de cada cuenta de Claude, por `ProfileID`.
    public var claude: [String: ClaudeSubscriptionInfo] = [:]
    public var chatGPT: ChatGPTSubscriptionInfo?
    /// Por clave de suscripción (`SubscriptionKey`).
    public var settings: [String: SubscriptionSettings] = [:]
    /// Por `ProfileID`: en Team se cancela cada plaza por separado.
    public var cancellations: [String: SubscriptionCancellation] = [:]
    /// Renovaciones ya avisadas, por clave de suscripción.
    public var notified: [String: Date] = [:]

    public init() {}
}

public final class SubscriptionStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(directoryURL: URL) {
        self.fileURL = directoryURL.appendingPathComponent("subscriptions.json")
    }

    public convenience init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Nombre histórico del proyecto: ver ProfileStore.vaultService.
        self.init(directoryURL: support.appendingPathComponent("ClaudeSwitch"))
    }

    public func load() -> SubscriptionLedger {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? SecureFileIO.readIfPresent(fileURL) else { return SubscriptionLedger() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode(SubscriptionLedger.self, from: data)) ?? SubscriptionLedger()
    }

    public func save(_ ledger: SubscriptionLedger) throws {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try SecureFileIO.writeAtomically(try encoder.encode(ledger), to: fileURL)
    }
}
