import Foundation
import Testing
@testable import SwitchBarCore

/// De quién es cada sesión. El 23 de diciembre de 2026 la sesión de una Team
/// acabó guardada en el perfil de una Ultra, que enseñó cuatro días los
/// límites (con ventana de 5 h) y los reinicios de la otra.

private struct Entorno {
    let engine: SwitchEngine
    let store: ClaudeCodeStore
    let profiles: ProfileStore
    let keychain: FakeKeychain
    let jsonURL: URL
}

private let enUnaHora = Int(Date().addingTimeInterval(3_600).timeIntervalSince1970 * 1_000)

private func makeEntorno() throws -> Entorno {
    let keychain = FakeKeychain()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let jsonURL = dir.appendingPathComponent(".claude.json")
    let store = ClaudeCodeStore(keychain: keychain, claudeJsonURL: jsonURL)
    let profiles = ProfileStore(keychain: keychain, directoryURL: dir)
    return Entorno(
        engine: SwitchEngine(
            store: store, profiles: profiles,
            defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!
        ),
        store: store, profiles: profiles, keychain: keychain, jsonURL: jsonURL
    )
}

private func identidad(_ cuenta: String, org: String = "o", extra: String = "") throws -> AccountIdentity {
    try AccountIdentity(oauthAccountJSON: Data("""
    {"accountUuid": "\(cuenta)", "emailAddress": "\(cuenta)@ejemplo.com", "organizationUuid": "\(org)"\(extra)}
    """.utf8))
}

private func sesion(_ token: String, caduca: Int = enUnaHora, anotada: String? = nil) throws -> OAuthCredentials {
    let sello = anotada.map { ", \"accountUuid\": \"\($0)\", \"organizationUuid\": \"o\"" } ?? ""
    return try OAuthCredentials(claudeAiOauthJSON: Data("""
    {"accessToken": "\(token)", "refreshToken": "ref-\(token)", "expiresAt": \(caduca)\(sello)}
    """.utf8))
}

private func ponerEnLlavero(_ e: Entorno, _ creds: OAuthCredentials) throws {
    try e.store.writeActiveCredentials(creds)
}

private func anotarEnClaudeJson(_ e: Entorno, _ cuenta: String) throws {
    let bloque = try JSONSerialization.jsonObject(with: identidad(cuenta).rawJSON)
    try JSONSerialization.data(withJSONObject: ["oauthAccount": bloque]).write(to: e.jsonURL)
}

/// La Team en uso y la Ultra guardada, como la noche del 22.
private func teamActivaYUltraGuardada() throws -> Entorno {
    let e = try makeEntorno()
    try e.profiles.saveProfile(identity: identidad("ultra"), credentials: sesion("tUltra"))
    try anotarEnClaudeJson(e, "team")
    try ponerEnLlavero(e, sesion("tTeam"))
    try e.engine.captureActiveAsProfile()
    return e
}

@Test func laRenovacionDeUnaCuentaNoSeGuardaEnOtra() throws {
    let e = try teamActivaYUltraGuardada()
    // Claude Code renueva la Team mientras otro programa anota la Ultra.
    try ponerEnLlavero(e, sesion("tTeam2"))
    try anotarEnClaudeJson(e, "ultra")

    #expect(throws: SwitchError.inconsistentActiveState) { try e.engine.syncActiveIntoProfile() }
    #expect(throws: SwitchError.inconsistentActiveState) { try e.engine.switchTo("team/o") }
    #expect(try e.profiles.credentials(for: "ultra/o")?.accessToken == "tUltra")
    #expect(try e.profiles.credentials(for: "team/o")?.accessToken == "tTeam")
}

@Test func conLaRespuestaDelServidorLaRenovacionLlegaASuCuenta() throws {
    let e = try teamActivaYUltraGuardada()
    try ponerEnLlavero(e, sesion("tTeam2"))
    try anotarEnClaudeJson(e, "ultra")

    let pendiente = try #require(try e.engine.activeCredentialsToConfirm())
    #expect(pendiente.accessToken == "tTeam2")
    e.engine.confirmOwner("team/o", of: pendiente)

    #expect(try e.engine.activeCredentialsToConfirm() == nil)
    #expect(try e.engine.restoreIdentityOfActiveCredentials()?.id == "team/o")
    #expect(try e.store.readActiveIdentity()?.id == "team/o")
    try e.engine.syncActiveIntoProfile()
    #expect(try e.profiles.credentials(for: "team/o")?.accessToken == "tTeam2")
    #expect(try e.profiles.credentials(for: "ultra/o")?.accessToken == "tUltra")
}

@Test func laRenovacionDeLaMismaCuentaSeRecogeSinPreguntar() throws {
    let e = try teamActivaYUltraGuardada()
    try ponerEnLlavero(e, sesion("tTeam2"))
    try e.engine.syncActiveIntoProfile()
    #expect(try e.profiles.credentials(for: "team/o")?.accessToken == "tTeam2")
}

@Test func unLoginDeOtraCuentaSeGuardaCuandoElServidorLaConfirma() throws {
    let e = try teamActivaYUltraGuardada()
    try ponerEnLlavero(e, sesion("tUltra2"))
    try anotarEnClaudeJson(e, "ultra")
    e.engine.confirmOwner("ultra/o", of: try sesion("tUltra2"))

    #expect(try e.engine.restoreIdentityOfActiveCredentials() == nil)
    try e.engine.syncActiveIntoProfile()
    #expect(try e.profiles.credentials(for: "ultra/o")?.accessToken == "tUltra2")
    // Desde entonces la última cuenta vista en el Llavero es ella.
    try ponerEnLlavero(e, sesion("tUltra3"))
    try e.engine.syncActiveIntoProfile()
    #expect(try e.profiles.credentials(for: "ultra/o")?.accessToken == "tUltra3")
}

@Test func laCuentaAnotadaJuntoAlTokenDecideSinServidor() throws {
    let ajena = try teamActivaYUltraGuardada()
    try ponerEnLlavero(ajena, sesion("tTeam2", anotada: "team"))
    try anotarEnClaudeJson(ajena, "ultra")
    #expect(throws: SwitchError.inconsistentActiveState) { try ajena.engine.syncActiveIntoProfile() }

    let propia = try teamActivaYUltraGuardada()
    try ponerEnLlavero(propia, sesion("tUltra2", anotada: "ultra"))
    try anotarEnClaudeJson(propia, "ultra")
    try propia.engine.syncActiveIntoProfile()
    #expect(try propia.profiles.credentials(for: "ultra/o")?.accessToken == "tUltra2")
}

@Test func elServidorMandaSobreLaCuentaAnotada() throws {
    let e = try teamActivaYUltraGuardada()
    let creds = try sesion("tTeam2", anotada: "ultra")
    try ponerEnLlavero(e, creds)
    try anotarEnClaudeJson(e, "ultra")
    e.engine.confirmOwner("team/o", of: creds)
    #expect(throws: SwitchError.inconsistentActiveState) { try e.engine.syncActiveIntoProfile() }
    #expect(throws: SwitchError.inconsistentActiveState) { try e.engine.captureActiveAsProfile() }
}

@Test func trasUnCambioDeCuentaSuRenovacionSeReconoce() throws {
    let e = try teamActivaYUltraGuardada()
    try e.engine.switchTo("ultra/o")
    try ponerEnLlavero(e, sesion("tUltra2"))
    try e.engine.syncActiveIntoProfile()
    #expect(try e.profiles.credentials(for: "ultra/o")?.accessToken == "tUltra2")
}

@Test func noSePreguntaPorUnaSesionConocidaNiCaducada() throws {
    let e = try teamActivaYUltraGuardada()
    #expect(try e.engine.activeCredentialsToConfirm() == nil)
    try ponerEnLlavero(e, sesion("tTeam2", caduca: 1))
    #expect(try e.engine.activeCredentialsToConfirm() == nil)
}

// MARK: - Reparación de un perfil con la sesión de otro

@Test func laSesionAjenaVuelveASuDuenaYLaCuentaPideLogin() throws {
    let e = try makeEntorno()
    try e.profiles.saveProfile(identity: identidad("ultra"), credentials: sesion("tTeam"))
    try e.profiles.saveProfile(identity: identidad("team"), credentials: sesion("viejo", caduca: 5))
    try e.profiles.markNeedsLogin("team/o", true)

    #expect(try e.profiles.returnSession(of: "ultra/o", to: "team/o", expectedAccessToken: "tTeam"))

    let perfiles = try e.profiles.loadProfiles()
    #expect(perfiles.first { $0.id == "ultra/o" }?.needsLogin == true)
    #expect(perfiles.first { $0.id == "ultra/o" }?.refreshTokenFingerprint == nil)
    #expect(try e.profiles.credentials(for: "ultra/o") == nil)
    let team = try #require(perfiles.first { $0.id == "team/o" })
    #expect(!team.needsLogin)
    #expect(team.refreshTokenFingerprint == AccountProfile.fingerprint(of: "ref-tTeam"))
    #expect(try e.profiles.credentials(for: "team/o")?.accessToken == "tTeam")
}

@Test func laDuenaConservaSuSesionSiEsMasReciente() throws {
    let e = try makeEntorno()
    try e.profiles.saveProfile(identity: identidad("ultra"), credentials: sesion("tTeam", caduca: 5))
    try e.profiles.saveProfile(identity: identidad("team"), credentials: sesion("reciente"))
    #expect(try e.profiles.returnSession(of: "ultra/o", to: "team/o", expectedAccessToken: "tTeam"))
    #expect(try e.profiles.credentials(for: "team/o")?.accessToken == "reciente")
}

@Test func noSeDevuelveUnaSesionQueYaHaCambiadoNiLaPropia() throws {
    let e = try makeEntorno()
    try e.profiles.saveProfile(identity: identidad("ultra"), credentials: sesion("nueva"))
    #expect(try !e.profiles.returnSession(of: "ultra/o", to: "team/o", expectedAccessToken: "vieja"))
    #expect(try !e.profiles.returnSession(of: "ultra/o", to: "ultra/o", expectedAccessToken: "nueva"))
    #expect(try e.profiles.credentials(for: "ultra/o")?.accessToken == "nueva")
}

// MARK: - Plan al día

@Test func elPlanDeUnaCuentaSinUsarSePoneAlDia() throws {
    let e = try makeEntorno()
    let max = ", \"organizationType\": \"claude_max\", \"organizationRateLimitTier\": \"default_claude_max_5x\", \"displayName\": \"Ana\""
    let ultra = ", \"organizationType\": \"claude_max\", \"organizationRateLimitTier\": \"default_claude_max_20x\""
    try e.profiles.saveProfile(identity: identidad("ana", extra: max), credentials: sesion("t"))
    #expect(try e.profiles.loadProfiles().first?.plan != .ultra)

    #expect(try e.profiles.updatePlan(of: "ana/o", from: identidad("ana", extra: ultra)))
    let perfil = try #require(try e.profiles.loadProfiles().first)
    #expect(perfil.plan == .ultra)
    #expect(try perfil.identity().asDictionary()["displayName"] as? String == "Ana")
    #expect(try e.profiles.credentials(for: "ana/o")?.accessToken == "t")

    // Sin cambios no reescribe, y nunca toma el plan de otro login.
    #expect(try !e.profiles.updatePlan(of: "ana/o", from: identidad("ana", extra: ultra)))
    #expect(try !e.profiles.updatePlan(of: "ana/o", from: identidad("ana", org: "otra", extra: max)))
}

@Test func unaUltraSinLecturasNoEnsenaVentanaDeCincoHoras() throws {
    let e = try makeEntorno()
    try e.profiles.saveProfile(
        identity: identidad("u", extra: ", \"organizationType\": \"claude_max\", \"organizationRateLimitTier\": \"default_claude_max_20x\""),
        credentials: sesion("tu")
    )
    try e.profiles.saveProfile(
        identity: identidad("t", extra: ", \"organizationType\": \"claude_team\""),
        credentials: sesion("tt")
    )
    let perfiles = try e.profiles.loadProfiles()
    let ultra = try #require(perfiles.first { $0.accountUuid == "u" })
    let team = try #require(perfiles.first { $0.accountUuid == "t" })
    #expect(!ultra.showsFiveHourLimit(nil))
    #expect(team.showsFiveHourLimit(nil))
    // Con lectura manda el servidor.
    var lectura = UsageSnapshot(fiveHour: nil, sevenDay: nil, sevenDayOpus: nil, fetchedAt: Date())
    #expect(ultra.showsFiveHourLimit(lectura))
    lectura.fiveHourLimitRemoved = true
    #expect(!ultra.showsFiveHourLimit(lectura))
}

// MARK: - Ventanas ya reiniciadas

@Test func unaVentanaYaReiniciadaNoConservaSuPorcentaje() {
    let ahora = Date()
    let pasado = ahora.addingTimeInterval(-60)
    let futuro = ahora.addingTimeInterval(60)
    let lectura = UsageSnapshot(
        fiveHour: UsageWindow(utilization: 40, resetsAt: futuro),
        sevenDay: UsageWindow(utilization: 99, resetsAt: pasado),
        sevenDayOpus: UsageWindow(utilization: 7, resetsAt: nil),
        fetchedAt: ahora.addingTimeInterval(-3_600)
    ).current(at: ahora)
    #expect(lectura.fiveHour?.utilization == 40)
    #expect(lectura.sevenDay?.utilization == 0)
    #expect(lectura.sevenDay?.resetsAt == pasado)
    #expect(lectura.sevenDayOpus?.utilization == 7)
}

@Test func olvidarUnaCuentaNoTocaLasDemas() {
    let muestra = UsageSample(UsageSnapshot(fiveHour: nil, sevenDay: nil, sevenDayOpus: nil, fetchedAt: Date()))
    var historial = UsageHistory(samplesByAccount: ["a": [muestra], "b": [muestra]])
    historial.forget("a")
    #expect(historial.samplesByAccount["a"] == nil)
    #expect(historial.samplesByAccount["b"]?.count == 1)
}

// MARK: - Dueña según el servidor

private final class PerfilProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("""
        {"account": {"uuid": "team", "email": "team@ejemplo.com"},
         "organization": {"uuid": "o", "organization_type": "claude_team", "subscription_status": "active",
                          "subscription_created_at": "2026-10-23T18:37:36Z"}}
        """.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func unaSolaConsultaDaLaDuenaYLaSuscripcion() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [PerfilProtocol.self]
    let api = AnthropicAPI(session: URLSession(configuration: configuration))
    let cuenta = try await api.fetchAccount(accessToken: "t")
    #expect(cuenta.identity.id == "team/o")
    #expect(cuenta.subscription?.status == "active")
}
