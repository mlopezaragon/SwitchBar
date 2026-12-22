import Foundation
import Testing
@testable import SwitchBarCore

private let oferta = LimitResetOffer.holiday2026
/// 22 de diciembre de 2026, 11:00 en Madrid.
private let ahora = ISO8601.parse("2026-12-22T10:00:00Z")!

private func fecha(_ iso: String) -> Date { ISO8601.parse(iso)! }

private func calendario(_ zona: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zona)!
    return calendar
}

private let madrid = calendario("Europe/Madrid")
private let pendiente = oferta.pending(calendar: madrid)

private func perfil(
    _ uuid: String = "u1", tipo: String = "claude_max", cuenta: String? = "2025-02-03T10:15:30.123456Z",
    suscripcion: String? = nil
) throws -> AccountProfile {
    var dict = ["accountUuid": uuid, "emailAddress": "\(uuid)@ejemplo.com", "organizationType": tipo]
    dict["accountCreatedAt"] = cuenta
    dict["subscriptionCreatedAt"] = suscripcion
    let identity = try AccountIdentity(oauthAccountJSON: JSONSerialization.data(withJSONObject: dict))
    return AccountProfile(identity: identity, subscriptionType: nil)
}

private func uso(semana: Double?, reinicio: Date?) -> UsageSnapshot {
    UsageSnapshot(
        fiveHour: nil, sevenDay: semana.map { UsageWindow(utilization: $0, resetsAt: reinicio) },
        sevenDayOpus: nil, fetchedAt: ahora, fiveHourLimitRemoved: true
    )
}

private func ultra(
    _ id: String, semana: Double, reinicio: Date?, pendiente: PendingLimitReset? = nil, ritmo: Double? = 8
) -> AccountUsageState {
    AccountUsageState(
        id: id, usage: uso(semana: semana, reinicio: reinicio), needsLogin: false,
        weeklyPace: ritmo, pendingReset: pendiente
    )
}

private let autonoma = AutoSwitchPolicy(
    triggerThreshold: 99, weeklyThreshold: 99, anticipatesExpiringQuota: true, switchesByPace: true
)

// MARK: - La oferta

@Test func laOfertaSoloValeDentroDeSusFechas() {
    #expect(LimitResetOffer.current(at: fecha("2026-12-21T18:59:59Z")) == nil)
    #expect(LimitResetOffer.current(at: ahora) == oferta)
    #expect(LimitResetOffer.current(at: fecha("2026-12-25T07:58:00Z")) == oferta)
    #expect(LimitResetOffer.current(at: fecha("2026-12-25T07:59:00Z")) == nil)
}

@Test func loTienenLosPlanesDePagoAnterioresAElla() throws {
    let octubre = "2026-10-20T09:15:20.452247Z"
    #expect(oferta.includes(try perfil()))
    #expect(oferta.includes(try perfil(suscripcion: octubre)))
    #expect(!oferta.includes(try perfil(cuenta: "2026-12-21T18:30:00Z")))
    // Una cuenta de hace años que se suscribe ahora no lo tiene…
    #expect(!oferta.includes(try perfil(suscripcion: "2026-12-22T08:00:00Z")))
    // …ni una plaza nueva en una Team de antes.
    #expect(oferta.includes(try perfil(tipo: "claude_team", cuenta: octubre, suscripcion: octubre)))
    #expect(!oferta.includes(try perfil(tipo: "claude_team", cuenta: "2026-12-22T08:00:00Z", suscripcion: octubre)))
    // Sin fechas se supone que sí; sin plan de pago, no.
    #expect(oferta.includes(try perfil(cuenta: nil)))
    #expect(!oferta.includes(try perfil(tipo: "claude_free")))
}

@Test func seCuentaConUsarloLaUltimaNocheYSeAnunciaEsaManana() {
    func plazos(_ zona: String) -> [Date] {
        let pendiente = oferta.pending(calendar: calendario(zona))
        return [pendiente.announcedAt, pendiente.plannedAt]
    }
    #expect(plazos("Europe/Madrid") == [fecha("2026-12-24T09:00:00Z"), fecha("2026-12-24T22:00:00Z")])
    #expect(plazos("America/Los_Angeles") == [fecha("2026-12-24T18:00:00Z"), fecha("2026-12-25T07:00:00Z")])
    #expect(plazos("Asia/Tokyo") == [fecha("2026-12-24T01:00:00Z"), fecha("2026-12-24T14:00:00Z")])
}

@Test func pasadaEsaNocheElPlazoEsSuCaducidad() {
    #expect(pendiente.deadline(now: ahora) == pendiente.plannedAt)
    #expect(pendiente.deadline(now: fecha("2026-12-24T23:00:00Z")) == pendiente.endsAt)
    #expect(pendiente.deadline(now: pendiente.endsAt) == nil)
}

// MARK: - Qué hacer con él

@Test func conSemanaPorGastarNoSeUsaTodavia() {
    let usage = uso(semana: 40, reinicio: fecha("2026-12-28T03:00:00Z"))
    #expect(pendiente.advice(for: usage, weeklyThreshold: 99, now: ahora) == .spendFirst)
}

@Test func conLaSemanaAgotadaSeUsaCuantoAntes() {
    // Se reinicia sola después de la noche prevista…
    let despues = uso(semana: 100, reinicio: fecha("2026-12-25T01:00:00Z"))
    #expect(pendiente.advice(for: despues, weeklyThreshold: 99, now: ahora) == .useNow)
    // …o tan poco antes que esperar deja menos tiempo del que cuesta.
    let pocoAntes = uso(semana: 99, reinicio: fecha("2026-12-24T01:00:00Z"))
    #expect(pendiente.advice(for: pocoAntes, weeklyThreshold: 99, now: ahora) == .useNow)
}

@Test func siSuSemanaSeReiniciaEnseguidaSeGuarda() {
    let reinicio = fecha("2026-12-22T12:00:00Z")
    #expect(pendiente.advice(for: uso(semana: 99, reinicio: reinicio), weeklyThreshold: 99, now: ahora)
        == .waitForWeeklyReset(reinicio))
}

@Test func laUltimaNocheSeUsaAunqueQuedeSemana() {
    let noche = pendiente.plannedAt
    let reinicio = fecha("2026-12-28T03:00:00Z")
    func consejo(_ semana: Double) -> PendingLimitReset.Advice {
        pendiente.advice(for: uso(semana: semana, reinicio: reinicio), weeklyThreshold: 99, now: noche)
    }
    #expect(consejo(20) == .useNow)
    #expect(consejo(2) == .useNow)
    // Sin casi nada gastado no devolvería nada.
    #expect(consejo(1) == .spendFirst)
    #expect(consejo(0) == .spendFirst)
}

// MARK: - Cuentas que ya lo han usado

private func lectura(_ iso: String, _ semana: Double, _ reinicio: String) -> UsageSample {
    UsageSample(at: fecha(iso), fiveHour: nil, sevenDay: semana, sevenDayResetsAt: fecha(reinicio))
}

@Test func elHistorialDiceQuienLoHaUsado() {
    let historial = UsageHistory(samplesByAccount: [
        "usado": [lectura("2026-12-21T22:28:00Z", 99, "2026-12-24T13:00:00Z"),
                  lectura("2026-12-21T22:39:00Z", 1, "2026-12-24T13:00:00Z")],
        // El reinicio de cada semana y un cambio de ciclo mueven la fecha.
        "semanal": [lectura("2026-12-22T00:01:00Z", 99, "2026-12-22T00:00:00Z"),
                    lectura("2026-12-22T00:05:00Z", 0, "2026-12-29T00:00:00Z")],
        "ciclo": [lectura("2026-12-22T05:00:00Z", 100, "2026-12-24T01:00:00Z"),
                  lectura("2026-12-22T05:05:00Z", 8, "2026-12-28T11:00:00Z")],
        // Un restablecimiento solo de Fable devuelve una parte.
        "fable": [lectura("2026-12-22T05:00:00Z", 60, "2026-12-24T01:00:00Z"),
                  lectura("2026-12-22T05:05:00Z", 45, "2026-12-24T01:00:00Z")],
        "anterior": [lectura("2026-12-21T10:00:00Z", 99, "2026-12-24T13:00:00Z"),
                     lectura("2026-12-21T10:05:00Z", 0, "2026-12-24T13:00:00Z")]
    ])
    func usado(_ cuenta: String) -> Date? { historial.weeklyResetUsed(by: cuenta, since: oferta.startsAt) }
    #expect(usado("usado") == fecha("2026-12-21T22:39:00Z"))
    for cuenta in ["semanal", "ciclo", "fable", "anterior", "nadie"] {
        #expect(usado(cuenta) == nil, "\(cuenta)")
    }
}

@Test func loQueDiceElUsuarioMandaHastaQueSeVeaUsarOtro() throws {
    let cuenta = try perfil()
    func estado(detectado: String? = nil, _ marcas: LimitResetMarks = LimitResetMarks()) -> LimitResetStatus {
        .of(cuenta, resets: nil, detectedAt: detectado.map(fecha), marks: marcas, now: ahora, calendar: madrid)
    }
    #expect(estado() == .pending(pendiente))
    #expect(estado(detectado: "2026-12-21T22:39:00Z") == .used(at: fecha("2026-12-21T22:39:00Z")))
    // Uno detectado antes de que empezara la oferta es otro.
    #expect(estado(detectado: "2026-12-20T22:39:00Z") == .pending(pendiente))

    var marcas = LimitResetMarks()
    marcas.mark(cuenta.id, used: true, now: ahora)
    #expect(estado(marcas) == .used(at: nil))
    marcas.mark(cuenta.id, used: false, now: ahora)
    #expect(estado(detectado: "2026-12-21T22:39:00Z", marcas) == .pending(pendiente))
    #expect(estado(detectado: "2026-12-22T10:30:00Z", marcas) == .used(at: fecha("2026-12-22T10:30:00Z")))
}

@Test func unPlanPosteriorSePuedeCorregirAMano() throws {
    let nueva = try perfil(suscripcion: "2026-12-22T08:00:00Z")
    func estado(_ cuenta: AccountProfile, _ t: Date, _ marcas: LimitResetMarks = LimitResetMarks()) -> LimitResetStatus {
        .of(cuenta, resets: nil, detectedAt: nil, marks: marcas, now: t, calendar: madrid)
    }
    #expect(estado(nueva, ahora) == .excluded)
    var marcas = LimitResetMarks()
    marcas.mark(nueva.id, used: false, now: ahora)
    #expect(estado(nueva, ahora, marcas) == .pending(pendiente))
    // Sin plan de pago, o sin oferta, no hay nada que corregir.
    #expect(estado(try perfil(tipo: "claude_free"), ahora) == .none)
    #expect(estado(nueva, oferta.endsAt) == .none)
}

@Test func siElServidorLoEnsenaMandaElServidor() throws {
    let cuenta = try perfil()
    func estado(_ resets: LimitResets) -> LimitResetStatus {
        .of(cuenta, resets: resets, detectedAt: nil, now: ahora, calendar: madrid)
    }
    func lote(_ tipo: LimitResetGrant.Kind, quedan: Int) -> LimitResetGrant {
        LimitResetGrant(id: "x", kind: tipo, resetsLeft: quedan, resetsTotal: 1, endsAt: oferta.endsAt)
    }
    #expect(estado(LimitResets(eligible: true, grants: [lote(.full, quedan: 1)])) == .pending(pendiente))
    #expect(estado(LimitResets(eligible: true, grants: [lote(.full, quedan: 0)])) == .used(at: nil))
    #expect(estado(LimitResets(eligible: true, grants: [lote(.session, quedan: 1)])) == .none)
    // Hoy contesta que a esta app no se los enseña: no dice nada de la cuenta.
    #expect(estado(LimitResets(eligible: false, ineligibleReason: "surface", grants: [])) == .pending(pendiente))
}

@Test func lasMarcasSobrevivenAUnReinicio() throws {
    let nombre = "test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: nombre))
    defer { defaults.removePersistentDomain(forName: nombre) }
    var marcas = LimitResetMarks()
    marcas.mark("a", used: true, now: ahora)
    marcas.mark("b", used: false, now: ahora)
    AppPreferences(defaults: defaults).limitResetMarks = marcas
    #expect(AppPreferences(defaults: defaults).limitResetMarks == marcas)
}

// MARK: - Orden de las cuentas

@Test func elRestablecimientoPendienteAdelantaElPlazoDeLaSemana() {
    let domingo = fecha("2026-12-27T08:00:00Z"), lunes = fecha("2026-12-28T03:00:00Z")
    let gastado = ultra("gastado", semana: 5, reinicio: domingo)
    let porUsar = ultra("porUsar", semana: 5, reinicio: lunes, pendiente: pendiente)
    #expect(autonoma.weeklyExpiry(gastado, now: ahora) == domingo)
    #expect(autonoma.weeklyExpiry(porUsar, now: ahora) == pendiente.plannedAt)
    // La que pierde su semana el 24 va antes que la que se reinicia el 27.
    let agotada = ultra("a", semana: 99, reinicio: fecha("2026-12-24T01:00:00Z"))
    #expect(autonoma.decision(active: agotada, all: [gastado, porUsar], now: ahora) == "porUsar")
    #expect(autonoma.expiringQuotaTarget(active: gastado, all: [gastado, porUsar], now: ahora) == "porUsar")
    #expect(autonoma.expiringQuotaTarget(active: porUsar, all: [gastado, porUsar], now: ahora) == nil)
}

@Test func unReinicioPropioAnteriorSigueMandando() {
    let manana = fecha("2026-12-22T23:00:00Z")
    let usada = ultra("usada", semana: 13, reinicio: manana)
    let porUsar = ultra("porUsar", semana: 3, reinicio: fecha("2026-12-28T03:00:00Z"), pendiente: pendiente)
    let propia = ultra("propia", semana: 3, reinicio: manana, pendiente: pendiente)
    #expect(autonoma.weeklyExpiry(propia, now: ahora) == manana)
    #expect(autonoma.expiringQuotaTarget(active: porUsar, all: [usada, porUsar], now: ahora) == "usada")
}

@Test func laAutonomiaNoCuentaConUnRestablecimientoQueNadieHaUsado() {
    let cuenta = ultra("a", semana: 60, reinicio: fecha("2026-12-28T03:00:00Z"), pendiente: pendiente)
    let autonomia = autonoma.runway(cuenta, now: pendiente.plannedAt.addingTimeInterval(-3_600))
    #expect(autonomia == TimeInterval(5 * 3_600))
}

@Test func variasUltraConElMismoPlazoNoSePasanElTurno() {
    // Las últimas 24 h, con el mismo plazo todas: se gasta una detrás de otra.
    var semanas = ["a": 40.0, "b": 3.0, "c": 3.0, "d": 0.0]
    let reinicio = fecha("2026-12-28T03:00:00Z")
    var activa = "a", cambios = 0
    var ultimo = Date.distantPast
    var t = pendiente.plannedAt.addingTimeInterval(-24 * 3_600)
    while t < pendiente.plannedAt {
        let estados = semanas.map { ultra($0.key, semana: $0.value, reinicio: reinicio, pendiente: pendiente) }
        let actual = estados.first { $0.id == activa }!
        var destino = autonoma.decision(active: actual, all: estados, now: t)
        if destino == nil, t.timeIntervalSince(ultimo) >= 600 {
            destino = autonoma.expiringQuotaTarget(active: actual, all: estados, now: t)
        }
        if let destino { activa = destino; cambios += 1; ultimo = t }
        semanas[activa]! += 8 * 5 / 60
        t = t.addingTimeInterval(300)
    }
    #expect(cambios <= 3, "\(cambios) cambios en un día")
}

@Test(arguments: [2.0, 40.0])
func unaTeamConLaSemanaEnPeligroGastaSuVentanaDeUnaVez(semanaInicial: Double) {
    // La Ultra se reinicia antes; a la Team le falta el tiempo justo para
    // gastar su semana, y la Ultra también acaba por correr peligro. Antes se
    // pasaban el turno cada diez minutos.
    let reinicioUltra = fecha("2026-12-24T13:00:00Z"), reinicioTeam = fecha("2026-12-25T01:00:00Z")
    var ventana = 0.0, abreHasta: Date?, semanaTeam = 0.0, semanaUltra = semanaInicial
    var activa = "ultra", cambios = 0
    var ultimo = Date.distantPast
    var t = ahora
    let fin = ahora.addingTimeInterval(36 * 3_600)
    while t < fin {
        if let cierra = abreHasta, cierra <= t { ventana = 0; abreHasta = nil }
        let team = AccountUsageState(
            id: "team",
            usage: UsageSnapshot(
                fiveHour: UsageWindow(utilization: ventana, resetsAt: abreHasta),
                sevenDay: UsageWindow(utilization: semanaTeam, resetsAt: reinicioTeam),
                sevenDayOpus: nil, fetchedAt: t
            ),
            needsLogin: false, fiveHourPace: 60, fiveHourPaceUpper: activa == "team" ? 66 : nil,
            weeklyPerFiveHour: 0.165
        )
        let estados = [team, ultra("ultra", semana: semanaUltra, reinicio: reinicioUltra, ritmo: 4)]
        let actual = estados.first { $0.id == activa }!
        var destino = autonoma.decision(active: actual, all: estados, now: t)
        if destino == nil, t.timeIntervalSince(ultimo) >= 600 {
            destino = autonoma.expiringQuotaTarget(active: actual, all: estados, now: t)
        }
        if let destino { activa = destino; cambios += 1; ultimo = t }
        if activa == "team" {
            if abreHasta == nil { abreHasta = t.addingTimeInterval(5 * 3_600) }
            ventana += 5; semanaTeam += 5 * 0.165
        } else {
            semanaUltra += 4 * 5 / 60
        }
        t = t.addingTimeInterval(300)
    }
    // Ir y volver una vez por ventana de 5 h, como mucho.
    #expect(cambios <= 16, "\(cambios) cambios en día y medio")
    #expect(semanaTeam >= 30, "La Team solo ha gastado \(semanaTeam) puntos de su semana")
}

/// Un día y medio de trabajo entre una Team y una Ultra, leídas, medidas y
/// cambiadas como lo hace la app. En una Ultra no se ve cuánto se trabaja, y
/// una Team recién activada parece ir despacio porque la última media hora
/// incluye su rato en reposo: el ritmo medido depende de cuál esté activa.
private func cambiosDeUnaJornada(carga: Double, conRitmoHabitual: Bool = true) -> [Date] {
    let modelo = PaceModel(
        byAccount: ["team": TypicalPace(pointsPerHour: 28, measured: 36_000, weeklyPerFiveHour: 0.16)],
        weeklyByAccount: ["ultra": 4.2]
    )
    let reinicios = ["ultra": ahora.addingTimeInterval(50 * 3_600), "team": ahora.addingTimeInterval(58 * 3_600)]
    let paso: TimeInterval = 150
    var semanas = ["team": 0.0, "ultra": 3.0]
    var ventana = 0.0, cierra: Date?, dejadaPorRitmo: Date?
    var historial = UsageHistory()
    var leidas: [String: UsageSnapshot] = [:]
    var activa = "ultra", cambios: [Date] = []

    for n in 0..<(36 * 24) {
        let t = ahora.addingTimeInterval(Double(n) * paso)
        let reiniciada = cierra.map { $0 <= t } ?? false
        if reiniciada { ventana = 0; cierra = nil }
        for id in ["team", "ultra"] where id == activa || n % 4 == 0 || reiniciada {
            let lectura = UsageSnapshot(
                fiveHour: id == "team" ? UsageWindow(utilization: ventana.rounded(.down), resetsAt: cierra) : nil,
                sevenDay: UsageWindow(utilization: semanas[id]!.rounded(.down), resetsAt: reinicios[id]),
                sevenDayOpus: nil, fetchedAt: t, fiveHourLimitRemoved: id == "ultra"
            )
            leidas[id] = lectura
            historial.record(lectura, for: id)
        }
        var lecturas = historial.samples(for: "team")
        let ultima = UsageSample(leidas["team"]!)
        if ultima.at > lecturas.last!.at { lecturas.append(ultima) }
        let ritmo = UsagePace.current(lecturas, now: t)
        let contexto = PaceContext(
            model: modelo, activeID: activa, activePlan: nil, activeCurrent: activa == "team" ? ritmo : nil,
            standbyCurrent: activa == "team" ? [:] : ritmo.map { ["team": $0] } ?? [:]
        )
        let team = AccountUsageState(
            id: "team", usage: leidas["team"], needsLogin: false,
            fiveHourPace: contexto.expectedPace(for: "team", plan: nil, isActive: activa == "team"),
            fiveHourPaceUpper: contexto.activeCurrent?.upperPointsPerHour,
            weeklyPerFiveHour: contexto.weeklyPerFiveHour(for: "team", plan: nil),
            usualFiveHourPace: conRitmoHabitual ? contexto.usualPace(for: "team", plan: nil) : nil,
            leftByPace: dejadaPorRitmo.map { $0 > t } ?? false
        )
        let ultra = AccountUsageState(
            id: "ultra", usage: leidas["ultra"], needsLogin: false,
            weeklyPace: contexto.expectedWeeklyPace(for: "ultra", plan: nil),
            usualWeeklyPace: conRitmoHabitual ? contexto.usualWeeklyPace(for: "ultra", plan: nil) : nil
        )
        let actual = activa == "team" ? team : ultra
        let desdeElUltimo = cambios.last.map { t.timeIntervalSince($0) } ?? .infinity
        let agotada = autonoma.reachedThreshold(actual)
        var destino: String?
        if autonoma.shouldSwitch(active: actual) {
            if agotada || desdeElUltimo >= AutoSwitchPolicy.minimumServiceTime {
                destino = autonoma.decision(active: actual, all: [team, ultra], now: t)
                if destino != nil, !agotada { dejadaPorRitmo = cierra }
            }
        } else if desdeElUltimo >= 600 {
            destino = autonoma.expiringQuotaTarget(active: actual, all: [team, ultra], now: t)
        }
        if let destino { activa = destino; cambios.append(t) }

        if activa == "team" {
            if cierra == nil { cierra = t.addingTimeInterval(5 * 3_600) }
            let puntos = min(100 - ventana, 28 * carga * paso / 3_600)
            ventana += puntos
            semanas["team"]! += puntos * 0.16
        } else {
            semanas["ultra"]! += 4.2 * carga * paso / 3_600
        }
    }
    return cambios
}

/// Cambios que deshacen el anterior en un cuarto de hora o menos.
private func idasYVueltas(_ cambios: [Date]) -> Int {
    zip(cambios, cambios.dropFirst()).count { $1.timeIntervalSince($0) <= 900 }
}

@Test(arguments: [0.5, 1, 2])
func conElRitmoMedidoUnaTeamYUnaUltraNoSePasanElTurno(carga: Double) {
    let cambios = cambiosDeUnaJornada(carga: carga)
    #expect(idasYVueltas(cambios) == 0)
    #expect(cambios.count <= 14, "\(cambios.count) cambios en día y medio")
}

@Test func esaJornadaReproduceElVaivenSinElRitmoHabitual() {
    // Si dejara de hacerlo, el test anterior ya no comprobaría nada.
    #expect(idasYVueltas(cambiosDeUnaJornada(carga: 1, conRitmoHabitual: false)) > 20)
}

@Test func unaTeamDejadaPorRitmoNoRecuperaElTurnoEnEsaVentana() {
    func team(dejada: Bool) -> AccountUsageState {
        AccountUsageState(
            id: "team",
            usage: UsageSnapshot(
                fiveHour: UsageWindow(utilization: 78, resetsAt: ahora.addingTimeInterval(3 * 3_600)),
                sevenDay: UsageWindow(utilization: 20, resetsAt: ahora.addingTimeInterval(24 * 3_600)),
                sevenDayOpus: nil, fetchedAt: ahora
            ),
            needsLogin: false, fiveHourPace: 28, weeklyPerFiveHour: 0.16, leftByPace: dejada
        )
    }
    let despues = fecha("2026-12-28T03:00:00Z")
    let holgada = ultra("ultra", semana: 5, reinicio: despues)
    #expect(autonoma.expiringQuotaTarget(active: holgada, all: [holgada, team(dejada: false)], now: ahora) == "team")
    #expect(autonoma.expiringQuotaTarget(active: holgada, all: [holgada, team(dejada: true)], now: ahora) == nil)
    // Si la otra se agota, sigue sirviendo.
    let agotada = ultra("ultra", semana: 99, reinicio: despues)
    #expect(autonoma.decision(active: agotada, all: [agotada, team(dejada: true)], now: ahora) == "team")
}

// MARK: - Lecturas y ritmo

@Test func unaCuentaAgotadaConRestablecimientoSeMiraMasAMenudo() {
    let agotada = UsageSnapshot(
        fiveHour: nil, sevenDay: UsageWindow(utilization: 100, resetsAt: ahora.addingTimeInterval(200_000)),
        sevenDayOpus: nil, fetchedAt: ahora
    )
    func toca(a los: TimeInterval, _ restablecibles: Set<String>) -> Bool {
        UsagePollingSchedule().nextAccount(
            accounts: ["a"], active: nil, snapshots: ["a": agotada], blocked: [], activeInterval: 150,
            inactiveInterval: 180, resettable: restablecibles, now: ahora.addingTimeInterval(los)
        ) == "a"
    }
    #expect(!toca(a: 660, []))
    #expect(!toca(a: 300, ["a"]))
    #expect(toca(a: 660, ["a"]))
}

@Test func elRitmoMedidoAntesDeLaPromocionValeLaMitadDentro() throws {
    #expect(UsagePromotion.cost(at: fecha("2026-12-21T18:59:00Z")) == 1)
    #expect(UsagePromotion.cost(at: ahora) == 0.5)
    #expect(UsagePromotion.cost(at: fecha("2027-01-04T00:00:00Z")) == 1)
    // Ocho puntos por hora medidos la víspera son cuatro mientras dura.
    let inicio = fecha("2026-12-20T10:00:00Z"), reinicio = fecha("2026-12-27T08:00:00Z")
    let lecturas = (0...12).map { n in
        UsageSample(at: inicio.addingTimeInterval(Double(n) * 450), fiveHour: nil,
                    sevenDay: Double(n), sevenDayResetsAt: reinicio)
    }
    let vispera = try #require(UsagePace.typicalWeekly(pooling: [lecturas]))
    let dentro = try #require(UsagePace.typicalWeekly(pooling: [lecturas], now: ahora))
    #expect(abs(vispera - 8) < 0.01)
    #expect(abs(dentro - 4) < 0.01)
}

@Test func elRitmoDeLaUltimaMediaHoraSeConvierteAlAcabarLaPromocion() throws {
    // Diez puntos en veinte minutos, contando la mitad; recién acabada, el
    // mismo trabajo gasta el doble.
    let acaba = fecha("2027-01-04T00:00:00Z")
    let lecturas = [-1_500.0, -900, -300].enumerated().map { n, los in
        UsageSample(at: acaba.addingTimeInterval(los), fiveHour: Double(n) * 5,
                    fiveHourResetsAt: acaba.addingTimeInterval(7_200))
    }
    let dentro = try #require(UsagePace.current(lecturas, now: acaba.addingTimeInterval(-60)))
    let despues = try #require(UsagePace.current(lecturas, now: acaba.addingTimeInterval(60)))
    #expect(abs(dentro.pointsPerHour - 30) < 0.01)
    #expect(abs(despues.pointsPerHour - 60) < 0.01)
}

// MARK: - Avisos

private func candidata(_ id: String, leida: Date) -> LimitResetReminder.Candidate {
    LimitResetReminder.Candidate(id: id, pending: pendiente, readAt: leida)
}

@Test func cadaCuentaAgotadaSeAvisaUnaVezYVuelveALasDoceHoras() {
    var avisos = LimitResetReminder()
    var avisada: [String: Date] = [:]
    func avisa(a los: TimeInterval) -> [String] {
        let t = ahora.addingTimeInterval(los)
        let ids = avisos.due([candidata("a", leida: t)], notifiedAt: avisada, now: t).map(\.id)
        for id in ids { avisada[id] = t }
        return ids
    }
    #expect(avisa(a: 0) == ["a"])
    #expect(avisa(a: 5) == [])
    #expect(avisa(a: 11 * 3_600) == [])
    #expect(avisa(a: 12 * 3_600) == ["a"])
}

@Test func laUltimaNocheSeAvisaDeTodasYOtraVezAntesDeCaducar() {
    var avisos = LimitResetReminder()
    var avisada = ["a": pendiente.plannedAt.addingTimeInterval(-600)]
    func avisa(_ t: Date) -> [String] {
        let ids = avisos.due(
            ["a", "b"].map { candidata($0, leida: t.addingTimeInterval(-120)) }, notifiedAt: avisada, now: t
        ).map(\.id)
        for id in ids { avisada[id] = t }
        return ids
    }
    // Aunque de una se avisara diez minutos antes.
    #expect(avisa(pendiente.plannedAt) == ["a", "b"])
    #expect(avisa(pendiente.plannedAt.addingTimeInterval(3_600)) == [])
    #expect(avisa(fecha("2026-12-25T06:28:00Z")) == [])
    #expect(avisa(fecha("2026-12-25T06:29:00Z")) == ["a", "b"])
    #expect(avisa(fecha("2026-12-25T07:30:00Z")) == [])
}

@Test func conUnaLecturaViejaNoSeAvisa() {
    // Puede ser de antes de que el usuario lo usara.
    var avisos = LimitResetReminder()
    let vieja = candidata("a", leida: ahora.addingTimeInterval(-1_800))
    #expect(avisos.due([vieja], notifiedAt: [:], now: ahora) == [])
    #expect(avisos.due([vieja], notifiedAt: [:], now: ahora.addingTimeInterval(3_600)) == [])
}

@Test func alAbrirLaAppSeDaUnSoloAviso() {
    var avisos = LimitResetReminder()
    let vieja = ahora.addingTimeInterval(-3_600)
    // Se releen de una en una: con la primera todavía se espera.
    #expect(avisos.due([candidata("a", leida: ahora), candidata("b", leida: vieja)], notifiedAt: [:], now: ahora) == [])
    let luego = ahora.addingTimeInterval(60)
    #expect(avisos.due(
        [candidata("a", leida: ahora), candidata("b", leida: luego)], notifiedAt: [:], now: luego
    ).map(\.id) == ["a", "b"])
    // Una que no se puede leer no retiene el aviso de las demás.
    var otra = LimitResetReminder()
    #expect(otra.due([candidata("a", leida: ahora), candidata("b", leida: vieja)], notifiedAt: [:], now: ahora) == [])
    let diez = ahora.addingTimeInterval(600)
    #expect(otra.due(
        [candidata("a", leida: diez), candidata("b", leida: vieja)], notifiedAt: [:], now: diez
    ).map(\.id) == ["a"])
}

@Test func laUltimaNocheNoSeCallaUnaQueNoSePuedeLeer() {
    let noche = pendiente.plannedAt
    let sinLeer = candidata("b", leida: .distantPast)
    func ids(_ avisos: inout LimitResetReminder, _ t: Date) -> [String] {
        avisos.due([candidata("a", leida: t), sinLeer], notifiedAt: [:], now: t).map(\.id)
    }
    var avisos = LimitResetReminder()
    #expect(ids(&avisos, noche) == [])
    #expect(ids(&avisos, noche.addingTimeInterval(600)) == ["a", "b"])
    // A punto de caducar no hay tiempo que esperar.
    var tarde = LimitResetReminder()
    #expect(ids(&tarde, pendiente.endsAt.addingTimeInterval(-900)) == ["a", "b"])
}

@Test func laMananaDelUltimoDiaSeAvisaUnaVezDeLasQueQuedan() {
    var avisado: Date?
    func avisa(_ avisos: inout LimitResetReminder, _ t: Date) -> [String] {
        let ids = avisos.dueTonight(["a", "b"].map { candidata($0, leida: t) }, notifiedAt: avisado, now: t).map(\.id)
        if !ids.isEmpty { avisado = t }
        return ids
    }
    let manana = pendiente.announcedAt
    var avisos = LimitResetReminder()
    #expect(avisa(&avisos, manana.addingTimeInterval(-60)) == [])
    #expect(avisa(&avisos, manana) == ["a", "b"])
    #expect(avisa(&avisos, manana.addingTimeInterval(3_600)) == [])
    // Con el Mac cerrado por la mañana, al abrirlo; por la noche ya toca el otro aviso.
    avisado = nil
    #expect(avisa(&avisos, manana.addingTimeInterval(8 * 3_600)) == ["a", "b"])
    avisado = nil
    #expect(avisa(&avisos, pendiente.plannedAt) == [])
}
