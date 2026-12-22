import Foundation
import Testing
@testable import SwitchBarCore

private func perfil(_ identidad: String, needsLogin: Bool = false) throws -> AccountProfile {
    try AccountProfile(
        identity: AccountIdentity(oauthAccountJSON: Data(identidad.utf8)),
        subscriptionType: "max",
        needsLogin: needsLogin,
        refreshTokenFingerprint: AccountProfile.fingerprint(of: "ref-secreto")
    )
}

private func cuenta(
    _ profile: AccountProfile, usage: UsageSnapshot? = nil, activa: Bool = false
) -> LocalAPIState.AccountInput {
    LocalAPIState.AccountInput(
        profile: profile, usage: usage, isActive: activa, isStale: false, suggestsReconnect: false, hasEnded: false
    )
}

private let automaticoApagado = LocalAPIState.Automatic(enabled: false, byPace: true, paused: false, next: nil)
private let ahora = Date(timeIntervalSince1970: 1_800_000_000)

private func estado(_ cuentas: [LocalAPIState.AccountInput], codex: CodexLimits? = nil) -> LocalAPIState {
    LocalAPIState.make(
        accounts: cuentas, automatic: automaticoApagado, undoTarget: nil, forecast: nil, pace: nil,
        codex: codex, now: ahora
    )
}

@Test func elEstadoNoLlevaCorreosNiSecretos() throws {
    let conNombre = try perfil("""
    {"accountUuid": "u1", "emailAddress": "ana@ejemplo.com", "displayName": "Ana",
     "organizationType": "claude_max", "organizationName": "ana@ejemplo.com's Organization"}
    """)
    let nombreCorreo = try perfil("""
    {"accountUuid": "u2", "emailAddress": "luis@ejemplo.com", "displayName": "luis@ejemplo.com"}
    """)
    let equipo = try perfil("""
    {"accountUuid": "u3", "emailAddress": "eva@ejemplo.com", "organizationUuid": "o3",
     "organizationType": "claude_team", "organizationName": "Equipo"}
    """)
    let resultado = estado([cuenta(conNombre, activa: true), cuenta(nombreCorreo), cuenta(equipo)])
    let texto = String(decoding: try JSONEncoder().encode(resultado), as: UTF8.self)

    #expect(!texto.contains("@"))
    #expect(!texto.contains("ref-secreto"))
    #expect(!texto.contains(AccountProfile.fingerprint(of: "ref-secreto")))
    // Por correo: ana, eva, luis.
    #expect(resultado.accounts.map(\.name) == ["Ana", nil, nil])
    #expect(resultado.accounts.map(\.organization) == [nil, "Equipo", nil])
    #expect(resultado.accounts.map(\.plan) == ["max", "team", "max"])
}

@Test func lasCuentasSalenPorCorreoAunqueCambieLaActiva() throws {
    let b = try perfil(#"{"accountUuid": "uB", "emailAddress": "b@ejemplo.com"}"#)
    let a = try perfil(#"{"accountUuid": "uA", "emailAddress": "A@ejemplo.com"}"#)
    let c = try perfil(#"{"accountUuid": "uC", "emailAddress": "c@ejemplo.com"}"#)
    let conB = estado([cuenta(b, activa: true), cuenta(a), cuenta(c)])
    let conC = estado([cuenta(c, activa: true), cuenta(b), cuenta(a)])

    #expect(conB.accounts.map(\.id) == ["uA", "uB", "uC"])
    #expect(conC.accounts.map(\.id) == ["uA", "uB", "uC"])
    #expect(conB.accounts.map(\.active) == [false, true, false])
}

@Test func lasVentanasVanDeCeroAUnoYUnaCaducadaQuedaACero() throws {
    let profile = try perfil(#"{"accountUuid": "u1", "emailAddress": "a@ejemplo.com"}"#)
    let enUnaHora = ahora.addingTimeInterval(3_600)
    let usage = UsageSnapshot(
        fiveHour: UsageWindow(utilization: 62, resetsAt: enUnaHora),
        sevenDay: UsageWindow(utilization: 38, resetsAt: ahora.addingTimeInterval(-60)),
        sevenDayOpus: UsageWindow(utilization: 104, resetsAt: enUnaHora),
        fetchedAt: ahora
    )
    let ventanas = try #require(estado([cuenta(profile, usage: usage)]).accounts.first).windows

    #expect(ventanas.map(\.kind) == [.fiveHour, .week, .weekFable])
    #expect(ventanas[0].used == 0.62)
    #expect(ventanas[0].resetsAt == enUnaHora.timeIntervalSince1970)
    #expect(ventanas[1].used == 0)
    #expect(ventanas[1].resetsAt == nil)
    #expect(ventanas[2].used == 1)
}

@Test func sinVentanaDeCincoHorasEsUnCeroSalvoEnUltra() throws {
    let profile = try perfil(#"{"accountUuid": "u1", "emailAddress": "a@ejemplo.com"}"#)
    let semana = UsageWindow(utilization: 10, resetsAt: ahora.addingTimeInterval(86_400))
    let sinAbrir = UsageSnapshot(fiveHour: nil, sevenDay: semana, sevenDayOpus: nil, fetchedAt: ahora)
    let ultra = UsageSnapshot(
        fiveHour: nil, sevenDay: semana, sevenDayOpus: nil, fetchedAt: ahora, fiveHourLimitRemoved: true
    )

    let abierta = try #require(estado([cuenta(profile, usage: sinAbrir)]).accounts.first)
    #expect(abierta.windows.first?.kind == .fiveHour)
    #expect(abierta.windows.first?.used == 0)
    let sinLimite = try #require(estado([cuenta(profile, usage: ultra)]).accounts.first)
    #expect(sinLimite.windows.map(\.kind) == [.week])
    #expect(sinLimite.noFiveHourLimit)
}

@Test func laPrevisionNoAvisaEnCadaRondaSiNoPasaNada() throws {
    let profile = try perfil(#"{"accountUuid": "u1", "emailAddress": "a@ejemplo.com"}"#)
    let usage = UsageSnapshot(
        fiveHour: UsageWindow(utilization: 40, resetsAt: ahora.addingTimeInterval(4 * 3_600)),
        sevenDay: nil, sevenDayOpus: nil, fetchedAt: ahora
    )
    let uso = AccountUsageState(id: profile.id, usage: usage, needsLogin: false, fiveHourPace: 60)
    // Media hora de rondas de 5 s sin que cambie el uso de ninguna cuenta.
    var distintos = 0
    var ultimo: LocalAPIState?
    for ronda in 0..<360 {
        let now = ahora.addingTimeInterval(Double(ronda) * 5)
        let prevision = try #require(CoveragePlanner.forecast(
            activeID: profile.id, states: [uso], policy: AutoSwitchPolicy(switchesByPace: true),
            basis: .currentPace, now: now
        ))
        let resultado = LocalAPIState.make(
            accounts: [cuenta(profile, usage: usage, activa: true)], automatic: automaticoApagado,
            undoTarget: nil, forecast: prevision, pace: 60, codex: nil, now: now
        )
        let seAcaba = try #require(prevision.runsOutAt).timeIntervalSince1970
        let dicho = try #require(resultado.forecast?.runsOutAt)
        #expect(dicho <= seAcaba && seAcaba - dicho < 300)
        if resultado != ultimo { distintos += 1 }
        ultimo = resultado
    }
    // Uno cada 5 minutos, y no uno en cada ronda.
    #expect(distintos <= 7)
}

@Test func unaCuentaQuePideEntrarLoDice() throws {
    let profile = try perfil(#"{"accountUuid": "u1", "emailAddress": "a@ejemplo.com"}"#, needsLogin: true)
    let resultado = try #require(estado([cuenta(profile)]).accounts.first)
    #expect(resultado.needsLogin)
    #expect(resultado.windows.isEmpty)
}

@Test func unaCuentaCompartidaLlevaSusTopesYLasDemasNada() throws {
    var compartida = try perfil(#"{"accountUuid": "u1", "emailAddress": "a@ejemplo.com"}"#)
    compartida.sharedFiveHourCap = 60
    compartida.sharedWeeklyCap = 70
    let sola = try perfil(#"{"accountUuid": "u2", "emailAddress": "b@ejemplo.com"}"#)
    let cuentas = estado([cuenta(compartida), cuenta(sola)]).accounts
    // El perfil los guarda de 0 a 100, y la API da todos los porcentajes de 0 a 1.
    #expect(cuentas.first { $0.id == compartida.id }?.sharedCaps == LocalAPICaps(fiveHour: 0.6, weekly: 0.7))
    #expect(cuentas.first { $0.id == sola.id }?.sharedCaps == nil)
}

@Test func losTopesQueSeAceptanSonLosQueDejaElPanel() {
    #expect(LocalAPICaps(fiveHour: nil, weekly: nil).isValid)
    #expect(LocalAPICaps(fiveHour: 0.1, weekly: 0.95).isValid)
    #expect(LocalAPICaps(fiveHour: 0.6, weekly: 0.6).isValid)
    // 0,7 × 100 y 0,35 × 100 no dan justo 70 y 35.
    #expect(LocalAPICaps(fiveHour: 0.7, weekly: 0.35).isValid)
    // Los dos o ninguno, del 10 al 95 % y de 5 en 5, como los deslizadores.
    #expect(!LocalAPICaps(fiveHour: nil, weekly: 0.6).isValid)
    #expect(!LocalAPICaps(fiveHour: 0.6, weekly: nil).isValid)
    #expect(!LocalAPICaps(fiveHour: 0.05, weekly: 0.6).isValid)
    #expect(!LocalAPICaps(fiveHour: 0.6, weekly: 1).isValid)
    #expect(!LocalAPICaps(fiveHour: 0.62, weekly: 0.6).isValid)
    #expect(!LocalAPICaps(fiveHour: 0.6, weekly: 0.975).isValid)
    // En tanto por ciento y no de 0 a 1, o sin número.
    #expect(!LocalAPICaps(fiveHour: 60, weekly: 60).isValid)
    #expect(!LocalAPICaps(fiveHour: .nan, weekly: 0.6).isValid)
    #expect(!LocalAPICaps(fiveHour: .infinity, weekly: 0.6).isValid)
}

@Test func losTopesSeGuardanDe0A100ComoLosEnsenaElPanel() {
    let topes = LocalAPICaps(fiveHour: 0.7, weekly: 0.35)
    #expect(topes.percents.fiveHour == 70)
    #expect(topes.percents.weekly == 35)
    #expect(LocalAPICaps(fiveHour: nil, weekly: nil).percents.fiveHour == nil)
}

@Test func cambiarDecideComoElPanelYConOtroCambioEnMarchaEspera() throws {
    let activa = try perfil(#"{"accountUuid": "uA", "emailAddress": "a@ejemplo.com"}"#)
    let otra = try perfil(#"{"accountUuid": "uB", "emailAddress": "b@ejemplo.com"}"#)
    let pideEntrar = try perfil(#"{"accountUuid": "uC", "emailAddress": "c@ejemplo.com"}"#, needsLogin: true)
    func decide(_ profile: AccountProfile?, isSwitching: Bool = false) -> LocalAPIAction {
        .forSwitch(to: profile, activeID: activa.id, isSwitching: isSwitching)
    }

    #expect(decide(otra) == .start)
    #expect(decide(activa) == .nothingToDo)
    #expect(decide(pideEntrar) == .refuse(.needsLogin))
    #expect(decide(nil) == .refuse(.notFound))
    // La que aún consta como activa tampoco se da por buena: puede estar a
    // punto de dejar de serlo.
    for profile in [otra, activa, pideEntrar, nil] {
        #expect(decide(profile, isSwitching: true) == .refuse(.busy))
    }
}

@Test func deshacerEsperaAlCambioEnMarchaAntesDeDecirQueNoHayNada() {
    #expect(LocalAPIAction.forUndo(canUndo: true, isSwitching: false) == .start)
    #expect(LocalAPIAction.forUndo(canUndo: false, isSwitching: false) == .refuse(.nothingToUndo))
    #expect(LocalAPIAction.forUndo(canUndo: false, isSwitching: true) == .refuse(.busy))
    #expect(LocalAPIAction.forUndo(canUndo: true, isSwitching: true) == .refuse(.busy))
}

@Test func codexSaleConSusVentanasYUnaCaducadaACero() throws {
    let limits = CodexLimits(
        windows: [
            CodexRateWindow(usedPercent: 24, windowMinutes: 300, resetsAt: ahora.addingTimeInterval(-1)),
            CodexRateWindow(usedPercent: 71, windowMinutes: 10_080, resetsAt: ahora.addingTimeInterval(3_600))
        ],
        planType: "pro", credits: nil, limitReached: true, observedAt: ahora.addingTimeInterval(-600)
    )
    let codex = try #require(estado([], codex: limits).codex)

    #expect(codex.plan == "pro")
    #expect(codex.windows.map(\.minutes) == [300, 10_080])
    #expect(codex.windows.map(\.used) == [0, 0.71])
    // Una ventana que se reinició ya no está llena.
    #expect(!codex.limitReached)
}

private func ledger(_ filas: [(String, String, String, Int64)]) -> TokenUsageLedger {
    var ledger = TokenUsageLedger()
    for (dia, cuenta, modelo, entrada) in filas {
        ledger.add(
            TokenCounts(input: entrada, output: 0, cacheWrite5m: 0, cacheWrite1h: 0, cacheRead: 0, webSearches: 0, messages: 1),
            to: UsageBucketKey(day: LocalDay.parse(dia) ?? 0, account: cuenta, model: modelo, variant: [])
        )
    }
    return ledger
}

@Test func elConsumoCuentaLosDiasDelPeriodoEnLaZonaDelMac() throws {
    let madrid = try #require(TimeZone(identifier: "Europe/Madrid"))
    // 23:30 del 16 de diciembre en UTC ya es día 17 en Madrid.
    let noche = try #require(ISO8601DateFormatter().date(from: "2026-12-16T23:30:00Z"))
    let registro = ledger([
        ("2026-12-17", "u1", "claude-opus-5-5", 1_000_000),
        ("2026-12-11", "u1", "claude-opus-5-5", 500_000),
        ("2026-12-10", "u1", "claude-opus-5-5", 9_000_000),
        ("2026-12-17", "codex:x", "gpt-6-sol", 1_000_000),
        ("2026-12-17", "u2", "modelo-sin-precio", 7)
    ])

    let hoy = LocalAPIUsage.make(ledger: registro, range: .day, account: nil, now: noche, timeZone: madrid)
    #expect(hoy.days.map(\.day) == ["2026-12-17"])
    #expect(hoy.tokens == 2_000_007)
    #expect(hoy.unpricedTokens == 7)
    #expect(abs(hoy.cost - 6) < 1e-9)

    let semana = LocalAPIUsage.make(ledger: registro, range: .week, account: "u1", now: noche, timeZone: madrid)
    #expect(semana.days.count == 7)
    #expect(semana.days.first?.day == "2026-12-11")
    #expect(semana.days.last?.day == "2026-12-17")
    #expect(semana.days.map(\.tokens) == [500_000, 0, 0, 0, 0, 0, 1_000_000])
    #expect(semana.models.map(\.name) == ["Opus 5.5"])
    #expect(abs(semana.cost - 6) < 1e-9)

    let codex = LocalAPIUsage.make(ledger: registro, range: .month, account: "codex", now: noche, timeZone: madrid)
    #expect(codex.days.count == 30)
    #expect(codex.tokens == 1_000_000)
    #expect(codex.models.map(\.id) == ["gpt-6-sol"])
}

@Test func todoEmpiezaElPrimerDiaGuardadoYCadaDiaLlevaSusModelos() throws {
    let madrid = try #require(TimeZone(identifier: "Europe/Madrid"))
    let noche = try #require(ISO8601DateFormatter().date(from: "2026-12-16T23:30:00Z"))
    let registro = ledger([
        ("2026-12-17", "u1", "claude-opus-5-5", 1_000_000),
        ("2026-12-17", "u1", "claude-sonnet-5", 300_000),
        ("2026-11-02", "u1", "claude-opus-5-5", 500_000),
        ("2026-10-20", "u2", "claude-opus-5-5", 40_000)
    ])

    let todo = LocalAPIUsage.make(ledger: registro, range: .all, account: "u1", now: noche, timeZone: madrid)
    // Del 2 de noviembre, el primer día de u1, al 17 de diciembre: 29 días más 17.
    #expect(todo.range == .all)
    #expect(todo.days.count == 46)
    #expect(todo.days.first?.day == "2026-11-02")
    #expect(todo.days.last?.day == "2026-12-17")
    #expect(todo.tokens == 1_800_000)
    #expect(todo.days.map(\.tokens).reduce(0, +) == todo.tokens)

    let hoy = try #require(todo.days.last)
    #expect(Set(hoy.models.map(\.name)) == ["Opus 5.5", "Sonnet 5"])
    #expect(hoy.models.map(\.tokens).reduce(0, +) == hoy.tokens)
    #expect(abs(hoy.models.map(\.cost).reduce(0, +) - hoy.cost) < 1e-9)
    #expect(hoy.models.map(\.cost) == hoy.models.map(\.cost).sorted(by: >))
    // Un día sin uso sale, a cero y sin modelos.
    #expect(todo.days.dropFirst().first.map { $0.tokens == 0 && $0.models.isEmpty } == true)

    // Todas las cuentas empiezan en el primer día de cualquiera; sin nada guardado, solo hoy.
    #expect(LocalAPIUsage.make(ledger: registro, range: .all, account: nil, now: noche, timeZone: madrid).days.first?.day == "2026-10-20")
    let vacio = LocalAPIUsage.make(ledger: TokenUsageLedger(), range: .all, account: nil, now: noche, timeZone: madrid)
    #expect(vacio.days.map(\.day) == ["2026-12-17"])
    // Los demás periodos no cambian, y sus días también llevan sus modelos.
    let semana = LocalAPIUsage.make(ledger: registro, range: .week, account: "u1", now: noche, timeZone: madrid)
    #expect(semana.days.count == 7)
    #expect(semana.days.last?.models.count == 2)
}

@Test func elHistorialPasaLosPorcentajesAFracciones() {
    let historial = LocalAPIHistory.make(account: "u1", samples: [
        UsageSample(at: ahora, fiveHour: 50, fiveHourResetsAt: ahora, sevenDay: nil, sevenDayResetsAt: nil)
    ])
    #expect(historial.samples.first?.fiveHour == 0.5)
    #expect(historial.samples.first?.week == nil)
    #expect(historial.samples.first?.fiveHourResetsAt == ahora.timeIntervalSince1970)
}
