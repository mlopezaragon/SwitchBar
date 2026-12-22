import Foundation
import SwitchBarCore

/// Una suscripción tal como la enseña la ventana de suscripciones: una
/// organización de Claude (con una plaza por cuenta en Team) o la cuenta de
/// ChatGPT con la que Codex tiene sesión.
struct SubscriptionRow: Identifiable, Equatable {
    enum Provider: Equatable {
        case claude
        case chatGPT
    }

    struct Seat: Identifiable, Equatable {
        let profile: AccountProfile
        let state: RenewalState?
        var id: String { profile.id }
    }

    /// Clave de la suscripción (`SubscriptionKey`).
    let id: String
    let provider: Provider
    /// Correo de la cuenta, o «Team · Ejemplo» si es de una organización.
    let title: String
    /// Nombre corto para el panel y los avisos.
    let shortTitle: String
    let planName: String?
    let accountPlan: AccountPlan?
    /// Plazas de Claude de esta suscripción (una en las personales).
    let seats: [Seat]
    /// Fecha común a todas las plazas, sin las cancelaciones de cada una.
    let baseState: RenewalState?
    /// Lo que se enseña en la fila: la plaza única, o la fecha común si hay
    /// alguna plaza que se renueva.
    let state: RenewalState?
    /// Alta de la suscripción, para explicar la estimación.
    let createdAt: Date?
    /// Precio al mes (por plaza en Team).
    let price: Double?
    let priceIsListPrice: Bool

    var isOrganization: Bool { accountPlan?.isOrganization == true }

    /// Plazas que se volverán a cobrar.
    var renewingSeats: Int {
        guard provider == .claude else { return state.map(Self.renews) == true ? 1 : 0 }
        return seats.filter { $0.state.map(Self.renews) == true }.count
    }

    /// Plazas canceladas o terminadas: lo que se deja de pagar.
    var stoppedSeats: Int {
        guard provider == .claude else { return state.map(Self.renews) == false ? 1 : 0 }
        return seats.filter { $0.state.map(Self.renews) == false }.count
    }

    static func renews(_ state: RenewalState) -> Bool {
        state.kind == .renews || state.kind == .paymentIssue
    }

    /// Orden de la lista: primero lo que se va a cobrar, por fecha; después lo
    /// cancelado, lo terminado y lo que no tiene fecha.
    var sortKey: (Int, Date) {
        guard let state else { return (3, .distantFuture) }
        let group: Int
        switch state.kind {
        case .renews, .paymentIssue: group = 0
        case .cancelled: group = 1
        case .ended: group = 2
        }
        return (group, state.date ?? .distantFuture)
    }
}

/// Renovaciones de las suscripciones: fechas, decisiones del usuario,
/// precios y avisos. Las fechas de Claude llegan de `AppState`, que es quien
/// tiene sus sesiones; la de ChatGPT se pide aquí, si el usuario lo activa.
@MainActor
@Observable
final class SubscriptionsModel {
    static let shared = SubscriptionsModel()

    private(set) var ledger: SubscriptionLedger
    private(set) var isCheckingChatGPT = false
    /// Por qué no se ha podido leer la suscripción de ChatGPT.
    private(set) var chatGPTIssue: String?

    var renewalNotices: Bool {
        didSet {
            guard renewalNotices != oldValue else { return }
            preferences.renewalNotices = renewalNotices
            if renewalNotices { checkRenewalNotices() }
        }
    }

    var chatGPTLookup: Bool {
        didSet {
            guard chatGPTLookup != oldValue else { return }
            preferences.chatGPTSubscriptionLookup = chatGPTLookup
            if chatGPTLookup {
                Task { await refreshChatGPT(force: true) }
            } else {
                // Sin la consulta no se conserva nada de lo que dijo OpenAI.
                ledger.chatGPT = nil
                chatGPTIssue = nil
                save()
            }
        }
    }

    @ObservationIgnored private let store = SubscriptionStore()
    @ObservationIgnored private let preferences = AppPreferences()
    @ObservationIgnored private let chatGPTAPI = ChatGPTSubscriptionAPI()
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var lastClaudeAttempt: [String: Date] = [:]
    @ObservationIgnored private var lastChatGPTAttempt: Date?

    /// Antelación de los avisos.
    static let noticeLead: TimeInterval = 3 * 24 * 3600
    /// Cada cuánto se vuelve a leer una suscripción: cambian muy de tarde en tarde.
    private static let claudeRefreshInterval: TimeInterval = 12 * 3600
    static let chatGPTRefreshInterval: TimeInterval = 6 * 3600
    private static let retryInterval: TimeInterval = 3600

    init() {
        ledger = store.load()
        renewalNotices = preferences.renewalNotices
        chatGPTLookup = preferences.chatGPTSubscriptionLookup
    }

    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            // Deja arrancar antes al resto de la app.
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                await self?.refreshChatGPT()
                self?.checkRenewalNotices()
                try? await Task.sleep(for: .seconds(30 * 60))
            }
        }
    }

    private func save() {
        do {
            try store.save(ledger)
        } catch {
            Diagnostics.subscriptions.error("no se pudo guardar: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Claude

    /// Toca volver a leer el perfil de esta cuenta. Se aprovecha una consulta
    /// de uso correcta, con su mismo token: no cuesta renovar ninguna sesión.
    func needsClaudeRefresh(_ profileID: String, now: Date = Date()) -> Bool {
        if let last = lastClaudeAttempt[profileID], now.timeIntervalSince(last) < Self.retryInterval {
            return false
        }
        guard let info = ledger.claude[profileID] else { return true }
        return now.timeIntervalSince(info.fetchedAt) >= Self.claudeRefreshInterval
    }

    func noteClaudeAttempt(_ profileID: String) {
        lastClaudeAttempt[profileID] = Date()
    }

    func record(_ info: ClaudeSubscriptionInfo, for profileID: String) {
        let previous = ledger.claude[profileID]
        ledger.claude[profileID] = info
        if previous?.status != info.status || previous?.createdAt != info.createdAt {
            Diagnostics.subscriptions.log(
                "\(Diagnostics.tag(profileID), privacy: .public) estado: \(info.status ?? "—", privacy: .public), alta: \(info.createdAt?.formatted(.iso8601) ?? "—", privacy: .public)"
            )
        }
        save()
        checkRenewalNotices()
    }

    private func claudeInfo(for profile: AccountProfile) -> ClaudeSubscriptionInfo? {
        ledger.claude[profile.id] ?? ClaudeSubscriptionInfo.fromIdentity(profile.identityJSON)
    }

    /// Lo que dice el servidor de la organización: entre las plazas de un
    /// Team, la lectura más reciente.
    private func organizationInfo(for key: String, profiles: [AccountProfile]) -> ClaudeSubscriptionInfo? {
        profiles
            .filter { SubscriptionKey.claude($0) == key }
            .compactMap(claudeInfo(for:))
            .max { $0.fetchedAt < $1.fetchedAt }
    }

    /// Situación de la suscripción de una cuenta de Claude.
    func state(for profile: AccountProfile, among profiles: [AccountProfile]? = nil, now: Date = Date()) -> RenewalState? {
        let key = SubscriptionKey.claude(profile)
        let info = organizationInfo(for: key, profiles: profiles ?? AppState.shared.profilesList)
            ?? claudeInfo(for: profile)
        return SubscriptionResolver.claude(
            info: info,
            settings: ledger.settings[key],
            cancellation: ledger.cancellations[profile.id],
            now: now
        )
    }

    /// Su suscripción terminó: el cambio automático ya no cuenta con ella.
    func hasEnded(_ profile: AccountProfile, now: Date = Date()) -> Bool {
        state(for: profile, now: now)?.hasEnded == true
    }

    /// Fecha común de la organización, sin la cancelación de ninguna plaza.
    private func baseState(forKey key: String, profiles: [AccountProfile], now: Date) -> RenewalState? {
        SubscriptionResolver.claude(
            info: organizationInfo(for: key, profiles: profiles),
            settings: ledger.settings[key],
            cancellation: nil,
            now: now
        )
    }

    // MARK: ChatGPT

    /// Situación de la suscripción de ChatGPT de la cuenta con la que Codex
    /// tiene sesión. Nada si la consulta está desactivada o el dato es de
    /// otra cuenta.
    func chatGPTState(for account: CodexAccount?, now: Date = Date()) -> RenewalState? {
        guard chatGPTLookup, let info = ledger.chatGPT else { return nil }
        if let current = account?.accountID, !info.accountID.isEmpty, info.accountID != current {
            return nil
        }
        return SubscriptionResolver.chatGPT(info: info, now: now)
    }

    /// Pregunta a OpenAI por la suscripción con la sesión de Codex de este
    /// Mac. Solo si el usuario lo ha activado; nunca renueva esa sesión.
    func refreshChatGPT(force: Bool = false, maxAge: TimeInterval = chatGPTRefreshInterval) async {
        guard chatGPTLookup, CodexModel.shared.includeCodex, !isCheckingChatGPT else { return }
        let now = Date()
        if !force {
            if let info = ledger.chatGPT,
               info.accountID == CodexModel.shared.account?.accountID ?? info.accountID,
               now.timeIntervalSince(info.fetchedAt) < maxAge {
                return
            }
            if let last = lastChatGPTAttempt, now.timeIntervalSince(last) < Self.retryInterval / 2 {
                return
            }
        }
        lastChatGPTAttempt = now
        let session = await Task.detached(priority: .utility) { CodexSession.current() }.value
        guard let session else {
            chatGPTIssue = L10n.tr("subscriptions.chatgpt.no_session")
            return
        }
        guard !session.isExpired(now: now) else {
            chatGPTIssue = L10n.tr("subscriptions.chatgpt.session_expired")
            return
        }
        isCheckingChatGPT = true
        defer { isCheckingChatGPT = false }
        do {
            let info = try await chatGPTAPI.fetch(with: session)
            if ledger.chatGPT != info {
                Diagnostics.subscriptions.log(
                    "ChatGPT: \(info.plan ?? "—", privacy: .public), renueva: \(info.renewsAt?.formatted(.iso8601) ?? "—", privacy: .public), se renovará: \(info.willRenew.map { $0 ? "sí" : "no" } ?? "—", privacy: .public)"
                )
            }
            ledger.chatGPT = info
            chatGPTIssue = nil
            save()
            checkRenewalNotices()
        } catch ChatGPTSubscriptionError.unauthorized {
            chatGPTIssue = L10n.tr("subscriptions.chatgpt.session_expired")
        } catch {
            Diagnostics.subscriptions.log("ChatGPT: fallo \(String(describing: error), privacy: .public)")
            chatGPTIssue = L10n.tr("subscriptions.chatgpt.failed")
        }
    }

    // MARK: Decisiones del usuario

    func settings(for key: String) -> SubscriptionSettings? {
        ledger.settings[key]
    }

    /// El usuario ha leído la fecha en la web del servicio. Se guarda con el
    /// alta vigente: si cambia, es otra suscripción y deja de valer.
    func confirmRenewal(_ date: Date, period: BillingPeriod, forKey key: String, createdAt: Date?) {
        var settings = ledger.settings[key] ?? SubscriptionSettings()
        settings.confirmedRenewal = date
        settings.confirmedPeriod = period
        settings.confirmedForCreatedAt = createdAt
        ledger.settings[key] = settings
        // Una cancelación anotada con la fecha anterior sigue la nueva.
        let profiles = AppState.shared.profilesList.filter { SubscriptionKey.claude($0) == key }
        if let next = baseState(forKey: key, profiles: profiles, now: Date())?.date {
            for profile in profiles {
                guard var cancellation = ledger.cancellations[profile.id] else { continue }
                cancellation.activeUntil = next
                ledger.cancellations[profile.id] = cancellation
            }
        }
        ledger.notified[key] = nil
        save()
        checkRenewalNotices()
    }

    func clearConfirmation(forKey key: String) {
        guard var settings = ledger.settings[key] else { return }
        settings.confirmedRenewal = nil
        settings.confirmedPeriod = nil
        settings.confirmedForCreatedAt = nil
        ledger.settings[key] = settings.isEmpty ? nil : settings
        ledger.notified[key] = nil
        save()
    }

    func setPrice(_ price: Double?, forKey key: String) {
        var settings = ledger.settings[key] ?? SubscriptionSettings()
        let cleaned = price.flatMap { $0 > 0 ? $0 : nil }
        guard settings.monthlyPrice != cleaned else { return }
        settings.monthlyPrice = cleaned
        ledger.settings[key] = settings.isEmpty ? nil : settings
        save()
    }

    /// Anota que el usuario ha cancelado esta cuenta (o quitado su plaza) en
    /// la web de Anthropic. SwitchBar no cancela nada.
    func setCancelled(_ cancelled: Bool, profile: AccountProfile) {
        if cancelled {
            let profiles = AppState.shared.profilesList
            let key = SubscriptionKey.claude(profile)
            guard let until = baseState(forKey: key, profiles: profiles, now: Date())?.date else { return }
            ledger.cancellations[profile.id] = SubscriptionCancellation(
                activeUntil: until,
                markedAt: Date(),
                forCreatedAt: organizationInfo(for: key, profiles: profiles)?.createdAt
            )
        } else {
            ledger.cancellations[profile.id] = nil
        }
        save()
    }

    // MARK: Filas

    func rows(profiles: [AccountProfile], codexAccount: CodexAccount?, now: Date = Date()) -> [SubscriptionRow] {
        var groups: [String: [AccountProfile]] = [:]
        var order: [String] = []
        for profile in profiles {
            let key = SubscriptionKey.claude(profile)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(profile)
        }
        var rows: [SubscriptionRow] = order.compactMap { key in
            guard let members = groups[key], let first = members.first else { return nil }
            let seats = members.map { profile in
                SubscriptionRow.Seat(profile: profile, state: state(for: profile, among: profiles, now: now))
            }
            let base = baseState(forKey: key, profiles: profiles, now: now)
            let shown: RenewalState?
            if seats.count == 1 {
                shown = seats[0].state
            } else if seats.contains(where: { $0.state.map(SubscriptionRow.renews) == true }) {
                shown = base
            } else {
                shown = seats.compactMap(\.state).min { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) } ?? base
            }
            let plan = first.plan
            let isOrganization = plan?.isOrganization == true
            let title: String
            let shortTitle: String
            if isOrganization {
                title = first.planLabel ?? first.emailAddress
                shortTitle = first.organizationName ?? title
            } else {
                title = first.emailAddress
                shortTitle = String(first.emailAddress.split(separator: "@").first ?? Substring(first.emailAddress))
            }
            let custom = ledger.settings[key]?.monthlyPrice
            let list = ListPrice.claude(plan)
            return SubscriptionRow(
                id: key,
                provider: .claude,
                title: title,
                shortTitle: shortTitle,
                planName: plan?.displayName,
                accountPlan: plan,
                seats: seats,
                baseState: base,
                state: shown,
                createdAt: organizationInfo(for: key, profiles: profiles)?.createdAt,
                price: custom ?? list,
                priceIsListPrice: custom == nil && list != nil
            )
        }
        if chatGPTLookup, let info = ledger.chatGPT,
           codexAccount?.accountID.map({ $0 == info.accountID || info.accountID.isEmpty }) ?? true {
            let key = SubscriptionKey.chatGPT(accountID: info.accountID)
            let state = SubscriptionResolver.chatGPT(info: info, now: now)
            let custom = ledger.settings[key]?.monthlyPrice
            let list = ListPrice.chatGPT(info.plan)
            let plan = info.plan.map(CodexUsage.planDisplayName)
            rows.append(SubscriptionRow(
                id: key,
                provider: .chatGPT,
                title: codexAccount?.email ?? "ChatGPT",
                shortTitle: "ChatGPT",
                planName: plan.map { "ChatGPT \($0)" } ?? "ChatGPT",
                accountPlan: nil,
                seats: [],
                baseState: state,
                state: state,
                createdAt: nil,
                price: custom ?? list,
                priceIsListPrice: custom == nil && list != nil
            ))
        }
        return rows.sorted { a, b in
            let ka = a.sortKey, kb = b.sortKey
            return ka.0 != kb.0 ? ka.0 < kb.0 : ka.1 < kb.1
        }
    }

    /// Próxima suscripción que se va a cobrar.
    func nextRenewal(profiles: [AccountProfile], codexAccount: CodexAccount?, now: Date = Date()) -> SubscriptionRow? {
        rows(profiles: profiles, codexAccount: codexAccount, now: now).first {
            $0.renewingSeats > 0 && $0.state?.date != nil
        }
    }

    // MARK: Avisos

    /// Avisa una vez de cada renovación que caiga en los próximos días, a
    /// tiempo de cancelarla si no se va a usar.
    func checkRenewalNotices(now: Date = Date()) {
        guard renewalNotices else { return }
        let rows = rows(
            profiles: AppState.shared.profilesList,
            codexAccount: CodexModel.shared.account,
            now: now
        )
        var changed = false
        for row in rows where row.renewingSeats > 0 {
            guard let state = row.state, let date = state.date,
                  date > now, date.timeIntervalSince(now) <= Self.noticeLead,
                  ledger.notified[row.id] != date else { continue }
            ledger.notified[row.id] = date
            changed = true
            Notifier.notify(
                title: L10n.tr("subscriptions.notice.title"),
                body: RenewalText.noticeBody(row: row, state: state, now: now)
            )
        }
        if changed { save() }
    }
}
