import Foundation
import Testing
@testable import SwitchBarCore

private func utc(_ text: String) -> Date {
    ISO8601.parse(text)!
}

// MARK: - Calendario de cobros

@Test func laRenovacionMensualEsElAniversarioDelAlta() {
    let anchor = utc("2026-04-19T15:20:30Z")
    let now = utc("2026-12-14T10:00:00Z")
    #expect(RenewalSchedule.next(anchor: anchor, period: .monthly, after: now) == utc("2026-12-19T15:20:30Z"))
    // El mismo día, pasada la hora del cobro, toca el mes siguiente.
    #expect(
        RenewalSchedule.next(anchor: anchor, period: .monthly, after: utc("2026-12-19T17:00:00Z"))
            == utc("2027-01-19T15:20:30Z")
    )
}

@Test func unAltaFuturaEsSuPropiaRenovacion() {
    let anchor = utc("2027-01-11T02:05:10Z")
    #expect(RenewalSchedule.next(anchor: anchor, period: .monthly, after: utc("2026-12-14T00:00:00Z")) == anchor)
}

@Test func unAltaDia31SeCobraElUltimoDiaDeLosMesesCortosYVuelveAl31() {
    let anchor = utc("2026-01-31T12:00:00Z")
    #expect(RenewalSchedule.next(anchor: anchor, period: .monthly, after: utc("2026-02-10T00:00:00Z")) == utc("2026-02-28T12:00:00Z"))
    #expect(RenewalSchedule.next(anchor: anchor, period: .monthly, after: utc("2026-03-01T00:00:00Z")) == utc("2026-03-31T12:00:00Z"))
}

@Test func laRenovacionAnualCuentaDoceMeses() {
    let anchor = utc("2025-03-05T12:10:05Z")
    #expect(RenewalSchedule.next(anchor: anchor, period: .yearly, after: utc("2026-12-14T00:00:00Z")) == utc("2027-03-05T12:10:05Z"))
}

@Test func losPeriodosDelServidorSeReconocen() {
    #expect(BillingPeriod(serverValue: "monthly") == .monthly)
    #expect(BillingPeriod(serverValue: "annual") == .yearly)
    #expect(BillingPeriod(serverValue: "weekly") == nil)
    #expect(BillingPeriod(serverValue: nil) == nil)
}

// MARK: - Respuestas de los servidores

/// Forma real de `GET /api/oauth/profile` (14-12-2026), sin datos personales.
private let claudeProfile = Data(#"""
{"account":{"uuid":"a","email":"x@example.com","created_at":"2026-10-20T11:30:00.542636Z"},
 "organization":{"uuid":"o","organization_type":"claude_team","billing_type":"stripe_subscription",
  "rate_limit_tier":"default_claude_max_5x","seat_tier":"team_tier_1",
  "subscription_status":"active","subscription_created_at":"2026-10-20T09:15:20.452247Z"}}
"""#.utf8)

@Test func elPerfilDeClaudeDaElEstadoYElAltaDeLaSuscripcion() throws {
    let info = try #require(ClaudeSubscriptionInfo.parse(profile: claudeProfile, fetchedAt: utc("2026-12-14T00:00:00Z")))
    #expect(info.status == "active")
    #expect(info.billingType == "stripe_subscription")
    #expect(abs(info.createdAt!.timeIntervalSince(utc("2026-10-20T09:15:20Z")) - 0.452247) < 0.001)
    #expect(!info.hasEnded)
    #expect(!info.hasPaymentIssue)
}

@Test func unPerfilSinSuscripcionNoInventaNada() {
    let data = Data(#"{"account":{"uuid":"a"},"organization":{"uuid":"o"}}"#.utf8)
    #expect(ClaudeSubscriptionInfo.parse(profile: data, fetchedAt: Date()) == nil)
}

@Test func laIdentidadDeClaudeCodeSirveDeEstimacionInicial() throws {
    let json = Data(#"{"accountUuid":"a","emailAddress":"x@example.com","subscriptionCreatedAt":"2026-04-19T15:20:30.066156Z","billingType":"stripe_subscription"}"#.utf8)
    let info = try #require(ClaudeSubscriptionInfo.fromIdentity(json))
    #expect(info.status == nil)
    #expect(info.fetchedAt == .distantPast)
    #expect(info.createdAt != nil)
}

@Test func elPerfilGuardaElAltaEnLaIdentidad() throws {
    let identity = try AnthropicAPI.identity(fromProfile: claudeProfile)
    let dict = try identity.asDictionary()
    #expect(dict["subscriptionCreatedAt"] as? String == "2026-10-20T09:15:20.452247Z")
}

/// Forma real de `accounts/check` (14-12-2026), recortada y sin datos personales.
private func accountsCheck(willRenew: Bool = true, cancelsAt: String? = nil, active: Bool = true) -> Data {
    let cancels = cancelsAt.map { "\"\($0)\"" } ?? "null"
    return Data(#"""
    {"accounts":{
      "acct-1":{"account":{"account_id":"acct-1","plan_type":"pro","is_trial":false},
        "last_active_subscription":{"subscription_id":"s","will_renew":\#(willRenew),"cancellation_outcome":null},
        "entitlement":{"subscription_id":"s","has_active_subscription":\#(active),"subscription_plan":"chatgptpro",
          "expires_at":"2027-01-11T08:05:10+00:00","renews_at":"2027-01-11T02:05:10+00:00",
          "cancels_at":\#(cancels),"billing_period":"monthly","scheduled_plan_change":null,"billing_currency":"USD"}},
      "default":{"account":{"account_id":"acct-1","plan_type":"pro"},
        "entitlement":{"has_active_subscription":true,"renews_at":"2027-01-11T02:05:10+00:00"}}},
     "user_created_at":1670000000}
    """#.utf8)
}

@Test func chatGPTDaLaFechaExactaDeRenovacion() throws {
    let info = try #require(ChatGPTSubscriptionInfo.parse(accountsCheck: accountsCheck(), accountID: "acct-1", fetchedAt: Date()))
    #expect(info.plan == "pro")
    #expect(info.renewsAt == utc("2027-01-11T02:05:10Z"))
    #expect(info.expiresAt == utc("2027-01-11T08:05:10Z"))
    #expect(info.willRenew == true)
    #expect(info.billingPeriod == .monthly)
    let state = try #require(SubscriptionResolver.chatGPT(info: info, now: utc("2026-12-14T00:00:00Z")))
    #expect(state == RenewalState(kind: .renews, date: utc("2027-01-11T02:05:10Z"), source: .server))
    #expect(state.cancelDeadline == utc("2027-01-10T02:05:10Z"))
}

@Test func unaCuentaDeChatGPTDesconocidaUsaLaPredeterminada() throws {
    let info = try #require(ChatGPTSubscriptionInfo.parse(accountsCheck: accountsCheck(), accountID: "otra", fetchedAt: Date()))
    #expect(info.renewsAt == utc("2027-01-11T02:05:10Z"))
    #expect(info.accountID == "otra")
}

@Test func chatGPTCanceladaSigueActivaHastaSuFin() throws {
    let now = utc("2026-12-14T00:00:00Z")
    let info = try #require(ChatGPTSubscriptionInfo.parse(
        accountsCheck: accountsCheck(willRenew: false, cancelsAt: "2027-01-11T02:05:10+00:00"),
        accountID: "acct-1", fetchedAt: now
    ))
    let state = try #require(SubscriptionResolver.chatGPT(info: info, now: now))
    #expect(state.kind == .cancelled)
    #expect(state.date == utc("2027-01-11T02:05:10Z"))
    #expect(state.cancelDeadline == nil)
    #expect(SubscriptionResolver.chatGPT(info: info, now: utc("2027-01-14T00:00:00Z"))?.kind == .ended)
}

@Test func chatGPTSinSuscripcionActivaHaTerminado() throws {
    let info = try #require(ChatGPTSubscriptionInfo.parse(accountsCheck: accountsCheck(active: false), accountID: "acct-1", fetchedAt: Date()))
    #expect(SubscriptionResolver.chatGPT(info: info)?.hasEnded == true)
}

@Test func unaFechaDeChatGPTYaPasadaSeAdelantaComoEstimacion() throws {
    let info = try #require(ChatGPTSubscriptionInfo.parse(accountsCheck: accountsCheck(), accountID: "acct-1", fetchedAt: Date()))
    let state = try #require(SubscriptionResolver.chatGPT(info: info, now: utc("2027-01-20T00:00:00Z")))
    #expect(state.kind == .renews)
    #expect(state.isEstimate)
    #expect(state.date == utc("2027-02-11T02:05:10Z"))
}

// MARK: - Claude: estimación, confirmación y cancelación

private let created = utc("2025-03-05T12:10:05Z")
private let now = utc("2026-12-14T10:00:00Z")
private let info = ClaudeSubscriptionInfo(status: "active", createdAt: created, billingType: "stripe_subscription", fetchedAt: now)

@Test func sinConfirmarLaFechaDeClaudeEsUnaEstimacion() throws {
    let state = try #require(SubscriptionResolver.claude(info: info, settings: nil, cancellation: nil, now: now))
    #expect(state.kind == .renews)
    #expect(state.source == .estimate)
    #expect(state.date == utc("2027-01-05T12:10:05Z"))
}

@Test func laFechaConfirmadaMandaSobreLaEstimacion() throws {
    let settings = SubscriptionSettings(
        confirmedRenewal: utc("2026-12-28T09:00:00Z"), confirmedPeriod: .monthly, confirmedForCreatedAt: created
    )
    let state = try #require(SubscriptionResolver.claude(info: info, settings: settings, cancellation: nil, now: now))
    #expect(state.source == .user)
    #expect(state.date == utc("2026-12-28T09:00:00Z"))
    // Pasada esa fecha, el calendario sigue desde ella.
    let later = SubscriptionResolver.claude(info: info, settings: settings, cancellation: nil, now: utc("2026-12-29T00:00:00Z"))
    #expect(later?.date == utc("2027-01-28T09:00:00Z"))
}

@Test func unaSuscripcionNuevaInvalidaLaConfirmacionYLaCancelacion() throws {
    let settings = SubscriptionSettings(confirmedRenewal: utc("2026-12-28T09:00:00Z"), confirmedForCreatedAt: created)
    let cancellation = SubscriptionCancellation(activeUntil: utc("2026-12-28T09:00:00Z"), markedAt: now, forCreatedAt: created)
    var renewed = info
    renewed.createdAt = utc("2027-02-02T08:00:00Z")
    let state = try #require(SubscriptionResolver.claude(
        info: renewed, settings: settings, cancellation: cancellation, now: utc("2027-02-10T00:00:00Z")
    ))
    #expect(state.kind == .renews)
    #expect(state.source == .estimate)
    #expect(state.date == utc("2027-03-02T08:00:00Z"))
}

@Test func unaCuentaCanceladaSigueActivaHastaSuFechaYLuegoTermina() throws {
    let cancellation = SubscriptionCancellation(activeUntil: utc("2027-01-05T12:10:05Z"), markedAt: now, forCreatedAt: created)
    let state = try #require(SubscriptionResolver.claude(info: info, settings: nil, cancellation: cancellation, now: now))
    #expect(state.kind == .cancelled)
    #expect(state.date == utc("2027-01-05T12:10:05Z"))
    #expect(!state.hasEnded)
    let after = try #require(SubscriptionResolver.claude(
        info: info, settings: nil, cancellation: cancellation, now: utc("2027-01-08T00:00:00Z")
    ))
    #expect(after.hasEnded)
}

@Test func elServidorPuedeDecirQueLaSuscripcionTermino() {
    var ended = info
    ended.status = "canceled"
    #expect(SubscriptionResolver.claude(info: ended, settings: nil, cancellation: nil, now: now)?.hasEnded == true)
    var pastDue = info
    pastDue.status = "past_due"
    #expect(SubscriptionResolver.claude(info: pastDue, settings: nil, cancellation: nil, now: now)?.kind == .paymentIssue)
}

@Test func sinAltaNiConfirmacionNoHayFecha() {
    let bare = ClaudeSubscriptionInfo(status: "active", createdAt: nil, billingType: nil, fetchedAt: now)
    #expect(SubscriptionResolver.claude(info: bare, settings: nil, cancellation: nil, now: now) == nil)
}

@Test func elPlazoParaCancelarEsUnDiaAntes() throws {
    let state = try #require(SubscriptionResolver.claude(info: info, settings: nil, cancellation: nil, now: now))
    #expect(state.cancelDeadline == utc("2027-01-04T12:10:05Z"))
}

// MARK: - Precios, sesión de Codex y almacén

@Test func losPreciosDeListaSoloCubrenLoQueNoEsAmbiguo() {
    #expect(ListPrice.claude(.ultra) == 200)
    #expect(ListPrice.claude(.max) == 100)
    #expect(ListPrice.claude(.team) == nil)
    #expect(ListPrice.chatGPT("pro") == 200)
    #expect(ListPrice.chatGPT("prolite") == nil)
}

private func jwt(_ claims: [String: Any]) -> String {
    let payload = try! JSONSerialization.data(withJSONObject: claims)
        .base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "eyJhbGciOiJub25lIn0.\(payload).firma"
}

@Test func laSesionDeCodexDaTokenCuentaYCaducidad() throws {
    let access = jwt(["exp": 1_798_000_000])
    let auth = Data(#"{"auth_mode":"chatgpt","tokens":{"access_token":"\#(access)","account_id":"acct-1","id_token":"x.y.z","refresh_token":"r"}}"#.utf8)
    let session = try #require(CodexSession.parse(authJSON: auth))
    #expect(session.accountID == "acct-1")
    #expect(session.expiresAt == Date(timeIntervalSince1970: 1_798_000_000))
    #expect(session.isExpired(now: Date(timeIntervalSince1970: 1_798_000_000)))
    #expect(!session.isExpired(now: Date(timeIntervalSince1970: 1_797_000_000)))
    #expect(CodexSession.parse(authJSON: Data(#"{"OPENAI_API_KEY":"sk"}"#.utf8)) == nil)
}

@Test func elAlmacenDeSuscripcionesConservaTodo() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("switchbar-subs-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SubscriptionStore(directoryURL: directory)
    #expect(store.load() == SubscriptionLedger())
    var ledger = SubscriptionLedger()
    ledger.claude["p"] = info
    ledger.chatGPT = try ChatGPTSubscriptionInfo.parse(accountsCheck: accountsCheck(), accountID: "acct-1", fetchedAt: now)
    ledger.settings["claude:o"] = SubscriptionSettings(confirmedRenewal: now, confirmedPeriod: .yearly, monthlyPrice: 125)
    ledger.cancellations["p"] = SubscriptionCancellation(activeUntil: now, markedAt: now, forCreatedAt: created)
    ledger.notified["claude:o"] = now
    try store.save(ledger)
    #expect(store.load() == ledger)
    let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent("subscriptions.json").path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}
