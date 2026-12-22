import Darwin
import Foundation
import Security
import Testing
@testable import SwitchBarCore

/// Carpeta corta: una dirección Unix no admite más de 104 bytes.
private func carpetaTemporal() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("sbapi-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// El hilo de las pruebas que esperan bloqueadas a que el servidor conteste.
///
/// El servidor contesta desde los hilos de Swift Concurrency, que son tantos
/// como núcleos. Si las pruebas esperasen en ellos, en un Mac con pocos los
/// ocuparían todos y la respuesta no llegaría nunca. `Cliente` y `conNC` son
/// suyos para que el compilador no deje usarlos desde otro sitio.
@globalActor actor HiloDeEspera {
    static let shared = HiloDeEspera()
    private let cola = DispatchSerialQueue(label: "pruebas de la API local")
    nonisolated var unownedExecutor: UnownedSerialExecutor { cola.asUnownedSerialExecutor() }
}

/// Cliente de pruebas. El tiempo de espera solo evita que un fallo cuelgue
/// los tests: si todo va bien, cada lectura vuelve en cuanto llega la línea.
@HiloDeEspera private final class Cliente {
    private let descriptor: Int32
    private var pendiente = Data()
    /// La última línea tal como llegó, para buscar en ella lo que no debe salir.
    private(set) var cruda = ""

    init(_ url: URL) throws {
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = try LocalAPIServer.address(for: url.path)
        let conectado = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard conectado == 0 else { throw POSIXError(.ECONNREFUSED) }
        var limite = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limite, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { close(descriptor) }

    func manda(_ texto: String) {
        let datos = Array(texto.utf8)
        _ = datos.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    }

    /// La siguiente línea, o `nil` si el servidor cerró.
    func linea() -> [String: Any]? {
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            if let fin = pendiente.firstIndex(of: 0x0A) {
                let linea = pendiente[pendiente.startIndex..<fin]
                pendiente = Data(pendiente[(fin + 1)...])
                cruda = String(decoding: linea, as: UTF8.self)
                return try? JSONSerialization.jsonObject(with: linea) as? [String: Any]
            }
            let leidos = read(descriptor, &buffer, buffer.count)
            guard leidos > 0 else { return nil }
            pendiente.append(buffer, count: leidos)
        }
    }

    func pide(_ texto: String) -> [String: Any]? {
        manda(texto + "\n")
        return linea()
    }

    /// Dice que no va a pedir más, sin dejar de leer.
    func cierraSuMitad() {
        shutdown(descriptor, SHUT_WR)
    }

    /// Si el servidor ha cerrado, que no es lo mismo que tardar.
    var cerrado: Bool {
        var byte: UInt8 = 0
        return read(descriptor, &byte, 1) == 0
    }
}

private struct AtiendeFijo: LocalAPIHandling {
    let appVersion = "9.9.9"

    func state() async -> LocalAPIState {
        LocalAPIState(
            accounts: [], automatic: .init(enabled: true, byPace: true, paused: false, next: nil),
            undo: nil, forecast: nil, pace: nil, codex: nil
        )
    }

    func usage(range: LocalAPIUsageRange, account: String?) async -> LocalAPIUsage {
        LocalAPIUsage.make(ledger: TokenUsageLedger(), range: range, account: account, now: Date())
    }

    func history(account: String) async -> LocalAPIHistory? { nil }
    func switchAccount(to profileID: String) async -> Result<String, LocalAPIErrorCode> { .failure(.busy) }
    func undo() async -> Result<String, LocalAPIErrorCode> { .failure(.nothingToUndo) }
    func setAutomatic(_ enabled: Bool) async -> Bool { enabled }
    func setSharedCaps(_ caps: LocalAPICaps, account: String) async -> Result<LocalAPICaps, LocalAPIErrorCode> { .failure(.failed) }
}

private func modo(_ path: String) -> mode_t {
    var info = stat()
    lstat(path, &info)
    return info.st_mode & 0o777
}

@Test func elSocketYSuCarpetaSoloSonDelUsuario() throws {
    let dir = try carpetaTemporal()
    let servidor = LocalAPIServer(directoryURL: dir, handler: AtiendeFijo())
    try servidor.start()
    defer { servidor.stop() }

    #expect(modo(servidor.socketURL.path) == 0o600)
    #expect(modo(dir.path) == 0o700)
}

@HiloDeEspera @Test func contestaHelloEstadoConsumoYAutomatico() throws {
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: AtiendeFijo(), trust: try confiaEnLasPruebas())
    try servidor.start()
    defer { servidor.stop() }
    let cliente = try Cliente(servidor.socketURL)

    let hola = try #require(cliente.pide(#"{"id": 1, "op": "hello"}"#))
    #expect(hola["id"] as? Int == 1)
    #expect(hola["ok"] as? Bool == true)
    #expect((hola["result"] as? [String: Any])?["api"] as? Int == LocalAPI.version)
    #expect((hola["result"] as? [String: Any])?["app"] as? String == "9.9.9")

    let estado = try #require(cliente.pide(#"{"id": 2, "op": "state"}"#))
    #expect(((estado["result"] as? [String: Any])?["automatic"] as? [String: Any])?["enabled"] as? Bool == true)

    let semana = try #require(cliente.pide(#"{"id": 3, "op": "usage", "range": "week"}"#))
    #expect(((semana["result"] as? [String: Any])?["days"] as? [Any])?.count == 7)

    let automatico = try #require(cliente.pide(#"{"id": 4, "op": "automatic", "enabled": false}"#))
    #expect((automatico["result"] as? [String: Any])?["enabled"] as? Bool == false)

    let cambio = try #require(cliente.pide(#"{"id": 5, "op": "switch", "account": "u1"}"#))
    #expect(cambio["ok"] as? Bool == false)
    #expect(cambio["error"] as? String == "busy")
}

/// Es lo que hace `echo … | nc -U` nada más preguntar.
@HiloDeEspera @Test func quienCierraSuMitadRecibeSusRespuestasYSeAcaba() throws {
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: AtiendeFijo())
    try servidor.start()
    defer { servidor.stop() }
    // Muchas veces: el cierre puede llegar antes o después de contestar.
    for _ in 0..<200 {
        let cliente = try Cliente(servidor.socketURL)
        cliente.manda("{\"id\": 1, \"op\": \"hello\"}\n{\"id\": 2, \"op\": \"watch\"}\n")
        cliente.cierraSuMitad()
        let ids = [cliente.linea(), cliente.linea()].compactMap { $0?["id"] as? Int }
        #expect(ids.sorted() == [1, 2])
        // También si pidió avisos: nadie queda apuntado sin poder irse.
        #expect(cliente.cerrado)
    }
}

/// Contestar a quien ya no está daría un SIGPIPE, que cierra la app entera.
@HiloDeEspera @Test func quienPreguntaYSeVaNoCierraSwitchBar() throws {
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: AtiendeFijo())
    try servidor.start()
    defer { servidor.stop() }
    for _ in 0..<200 {
        do {
            let conPrisa = try Cliente(servidor.socketURL)
            conPrisa.manda("{\"id\": 1, \"op\": \"hello\"}\n")
        }
        let otro = try Cliente(servidor.socketURL)
        #expect(otro.pide(#"{"id": 2, "op": "hello"}"#)?["id"] as? Int == 2)
    }
}

/// Con la firma que se pide para cambiar: si no, `switch` diría `forbidden` antes de mirar sus campos.
@HiloDeEspera @Test func loQueNoEntiendeLoContestaConUnCodigo() throws {
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: AtiendeFijo(), trust: try confiaEnLasPruebas())
    try servidor.start()
    defer { servidor.stop() }
    let cliente = try Cliente(servidor.socketURL)

    let desconocida = try #require(cliente.pide(#"{"id": 7, "op": "borrarTodo"}"#))
    #expect(desconocida["id"] as? Int == 7)
    #expect(desconocida["error"] as? String == "unknownOp")

    let sinCampo = try #require(cliente.pide(#"{"id": 8, "op": "switch"}"#))
    #expect(sinCampo["error"] as? String == "badRequest")

    let rota = try #require(cliente.pide(#"{"id": 9, "op": "#))
    #expect(rota["error"] as? String == "badRequest")
    #expect(rota["id"] is NSNull)

    let malTipo = try #require(cliente.pide(#"{"id": 10, "op": "usage", "range": "year"}"#))
    #expect(malTipo["id"] as? Int == 10)
    #expect(malTipo["error"] as? String == "badRequest")
}

@HiloDeEspera @Test func unaPeticionDemasiadoLargaCierraLaConexion() throws {
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: AtiendeFijo())
    try servidor.start()
    defer { servidor.stop() }
    let cliente = try Cliente(servidor.socketURL)

    cliente.manda(String(repeating: "x", count: LocalAPI.maxRequestBytes + 10))
    let respuesta = try #require(cliente.linea())
    #expect(respuesta["error"] as? String == "tooLarge")
    #expect(cliente.linea() == nil)

    // Los demás siguen atendidos.
    let otro = try Cliente(servidor.socketURL)
    #expect(otro.pide(#"{"id": 1, "op": "hello"}"#)?["ok"] as? Bool == true)
}

@HiloDeEspera @Test func losAvisosSoloLleganAQuienLosPide() throws {
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: AtiendeFijo())
    try servidor.start()
    defer { servidor.stop() }
    let atento = try Cliente(servidor.socketURL)
    let ajeno = try Cliente(servidor.socketURL)
    #expect(atento.pide(#"{"id": 1, "op": "watch"}"#)?["ok"] as? Bool == true)
    #expect(ajeno.pide(#"{"id": 1, "op": "hello"}"#)?["ok"] as? Bool == true)

    let leido = Date(timeIntervalSince1970: 1_800_000_000)
    servidor.broadcast(.usage(scannedAt: leido))

    let aviso = try #require(atento.linea())
    #expect(aviso["event"] as? String == "usage")
    #expect(aviso["scannedAt"] as? Double == leido.timeIntervalSince1970)
    // El aviso salió antes que esta respuesta: si le hubiera llegado, iría delante.
    #expect(ajeno.pide(#"{"id": 2, "op": "hello"}"#)?["id"] as? Int == 2)
}

@Test func noBorraLoQueNoEsUnSocketSuyo() throws {
    let dir = try carpetaTemporal()
    let ocupado = dir.appendingPathComponent(LocalAPI.socketName)
    try Data("no es un socket".utf8).write(to: ocupado)

    let servidor = LocalAPIServer(directoryURL: dir, handler: AtiendeFijo())
    #expect(throws: LocalAPIServer.StartError.pathOccupied) { try servidor.start() }
    #expect(try Data(contentsOf: ocupado) == Data("no es un socket".utf8))
}

@HiloDeEspera @Test func noLeQuitaElSocketAOtroSwitchBarEnMarcha() throws {
    let dir = try carpetaTemporal()
    let primero = LocalAPIServer(directoryURL: dir, handler: AtiendeFijo())
    try primero.start()
    defer { primero.stop() }

    let segundo = LocalAPIServer(directoryURL: dir, handler: AtiendeFijo())
    #expect(throws: LocalAPIServer.StartError.alreadyRunning) { try segundo.start() }
    #expect(try Cliente(primero.socketURL).pide(#"{"id": 1, "op": "hello"}"#)?["ok"] as? Bool == true)
}

/// Un socket que nadie escucha, como el que deja una app que se cerró de golpe.
private func dejaUnSocketHuerfano(en path: String) throws {
    let huerfano = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(huerfano) }
    var address = try LocalAPIServer.address(for: path)
    let enlazado = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(huerfano, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    #expect(enlazado == 0)
}

@HiloDeEspera @Test func unSocketAbandonadoSeSustituye() throws {
    let dir = try carpetaTemporal()
    let path = dir.appendingPathComponent(LocalAPI.socketName).path
    // También el que quedó a medio preparar, con su nombre provisional.
    try dejaUnSocketHuerfano(en: path)
    try dejaUnSocketHuerfano(en: path + ".new")

    let servidor = LocalAPIServer(directoryURL: dir, handler: AtiendeFijo())
    try servidor.start()
    defer { servidor.stop() }
    #expect(try Cliente(servidor.socketURL).pide(#"{"id": 1, "op": "hello"}"#)?["ok"] as? Bool == true)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == [LocalAPI.socketName])
}

@Test func alPararBorraSuSocketPeroNoUnoAjeno() throws {
    let dir = try carpetaTemporal()
    let servidor = LocalAPIServer(directoryURL: dir, handler: AtiendeFijo())
    try servidor.start()
    servidor.stop()
    #expect(!FileManager.default.fileExists(atPath: servidor.socketURL.path))

    try servidor.start()
    // Alguien lo sustituye mientras tanto: al parar, lo suyo se queda.
    try FileManager.default.removeItem(at: servidor.socketURL)
    try Data("ajeno".utf8).write(to: servidor.socketURL)
    servidor.stop()
    #expect(try Data(contentsOf: servidor.socketURL) == Data("ajeno".utf8))
}

@Test func noArrancaConUnaRutaLargaNiEnUnaCarpetaEnlazada() throws {
    let larga = FileManager.default.temporaryDirectory
        .appendingPathComponent(String(repeating: "c", count: 120))
    #expect(throws: LocalAPIServer.StartError.pathTooLong) {
        try LocalAPIServer(directoryURL: larga, handler: AtiendeFijo()).start()
    }

    let real = try carpetaTemporal()
    let enlace = real.deletingLastPathComponent().appendingPathComponent("sbln-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createSymbolicLink(at: enlace, withDestinationURL: real)
    defer { try? FileManager.default.removeItem(at: enlace) }
    #expect(throws: LocalAPIServer.StartError.insecureDirectory) {
        try LocalAPIServer(directoryURL: enlace, handler: AtiendeFijo()).start()
    }
}

// MARK: - Con el motor de cambio y credenciales falsas

/// Atiende con `SwitchEngine` sobre un Llavero en memoria y un
/// `~/.claude.json` temporal, como hace la app con el suyo.
private final class AtiendeConMotor: LocalAPIHandling, @unchecked Sendable {
    let appVersion = "prueba"
    let engine: SwitchEngine
    let profiles: ProfileStore

    init(engine: SwitchEngine, profiles: ProfileStore) {
        self.engine = engine
        self.profiles = profiles
    }

    func state() async -> LocalAPIState {
        let active = engine.activeProfileID()
        let saved = (try? profiles.loadProfiles()) ?? []
        return LocalAPIState.make(
            accounts: saved.map {
                LocalAPIState.AccountInput(
                    profile: $0, usage: nil, isActive: $0.id == active, isStale: false,
                    suggestsReconnect: false, hasEnded: false
                )
            },
            automatic: .init(enabled: false, byPace: true, paused: false, next: nil),
            undoTarget: engine.canUndo ? engine.undoTargetKey.map { ProfileID.currentKey(for: $0, profiles: saved) } : nil,
            forecast: nil, pace: nil, codex: nil, now: Date()
        )
    }

    func usage(range: LocalAPIUsageRange, account: String?) async -> LocalAPIUsage {
        LocalAPIUsage.make(ledger: TokenUsageLedger(), range: range, account: account, now: Date())
    }

    func history(account: String) async -> LocalAPIHistory? { nil }

    func switchAccount(to profileID: String) async -> Result<String, LocalAPIErrorCode> {
        do {
            return .success(try engine.switchTo(profileID).id)
        } catch SwitchError.profileNotFound {
            return .failure(.notFound)
        } catch SwitchError.profileNeedsLogin {
            return .failure(.needsLogin)
        } catch {
            return .failure(.failed)
        }
    }

    func undo() async -> Result<String, LocalAPIErrorCode> {
        do {
            return .success(try engine.undoLastSwitch().id)
        } catch SwitchError.nothingToUndo {
            return .failure(.nothingToUndo)
        } catch {
            return .failure(.failed)
        }
    }

    func setAutomatic(_ enabled: Bool) async -> Bool { enabled }

    /// Como la app: con la escritura de `ProfileStore`, y contesta lo que queda guardado.
    func setSharedCaps(_ caps: LocalAPICaps, account: String) async -> Result<LocalAPICaps, LocalAPIErrorCode> {
        guard (try? profiles.loadProfiles())?.contains(where: { $0.id == account }) == true else { return .failure(.notFound) }
        do {
            try profiles.setSharedCaps(fiveHour: caps.percents.fiveHour, weekly: caps.percents.weekly, for: account)
        } catch {
            return .failure(.failed)
        }
        guard let saved = (try? profiles.loadProfiles())?.first(where: { $0.id == account }) else { return .failure(.notFound) }
        return .success(LocalAPICaps(profile: saved) ?? LocalAPICaps(fiveHour: nil, weekly: nil))
    }
}

@HiloDeEspera @Test func cambiarYDeshacerPorLaAPIConCredencialesFalsas() throws {
    let dir = try carpetaTemporal()
    let keychain = FakeKeychain()
    let jsonURL = dir.appendingPathComponent(".claude.json")
    let store = ClaudeCodeStore(keychain: keychain, claudeJsonURL: jsonURL)
    let profiles = ProfileStore(keychain: keychain, directoryURL: dir)
    let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
    let engine = SwitchEngine(store: store, profiles: profiles, defaults: defaults)

    try keychain.writeString("""
    {"claudeAiOauth": {"accessToken": "acceso-secreto-A", "refreshToken": "renovar-secreto-A", "expiresAt": 1}}
    """, service: ClaudeCodeStore.credentialsService)
    try Data("""
    {"oauthAccount": {"accountUuid": "uA", "emailAddress": "a@ejemplo.com", "displayName": "Ana"}}
    """.utf8).write(to: jsonURL)
    try engine.captureActiveAsProfile()
    for (uuid, token) in [("uB", "B"), ("uC", "C")] {
        let identity = try AccountIdentity(oauthAccountJSON: Data("""
        {"accountUuid": "\(uuid)", "emailAddress": "\(uuid)@ejemplo.com"}
        """.utf8))
        let credentials = try OAuthCredentials(claudeAiOauthJSON: Data("""
        {"accessToken": "acceso-secreto-\(token)", "refreshToken": "renovar-secreto-\(token)", "expiresAt": 2}
        """.utf8))
        try profiles.saveProfile(identity: identity, credentials: credentials)
    }
    try profiles.markNeedsLogin("uC", true)

    let servidor = LocalAPIServer(
        directoryURL: dir, handler: AtiendeConMotor(engine: engine, profiles: profiles), trust: try confiaEnLasPruebas()
    )
    try servidor.start()
    defer { servidor.stop() }
    let cliente = try Cliente(servidor.socketURL)

    let antes = try #require(cliente.pide(#"{"id": 1, "op": "state"}"#)?["result"] as? [String: Any])
    #expect((antes["accounts"] as? [[String: Any]])?.map { $0["active"] as? Bool } == [true, false, false])
    for secreto in ["secreto", "@", "ejemplo.com"] {
        #expect(!cliente.cruda.contains(secreto))
    }

    let cambio = try #require(cliente.pide(#"{"id": 2, "op": "switch", "account": "uB"}"#))
    #expect((cambio["result"] as? [String: Any])?["active"] as? String == "uB")
    #expect(try store.readActiveCredentials()?.accessToken == "acceso-secreto-B")
    #expect(!cliente.cruda.contains("secreto"))

    let tras = try #require(cliente.pide(#"{"id": 3, "op": "state"}"#)?["result"] as? [String: Any])
    #expect(tras["undo"] as? String == "uA")

    let deshecho = try #require(cliente.pide(#"{"id": 4, "op": "undo"}"#))
    #expect((deshecho["result"] as? [String: Any])?["active"] as? String == "uA")
    #expect(try store.readActiveCredentials()?.accessToken == "acceso-secreto-A")
    #expect(cliente.pide(#"{"id": 5, "op": "undo"}"#)?["error"] as? String == "nothingToUndo")

    #expect(cliente.pide(#"{"id": 6, "op": "switch", "account": "uC"}"#)?["error"] as? String == "needsLogin")
    #expect(cliente.pide(#"{"id": 7, "op": "switch", "account": "nadie"}"#)?["error"] as? String == "notFound")
    #expect(try store.readActiveIdentity()?.id == "uA")
}

@HiloDeEspera @Test func losTopesDeUnaCuentaCompartidaSeGuardanConLaEscrituraDeSwitchBar() throws {
    let dir = try carpetaTemporal()
    let keychain = FakeKeychain()
    let store = ClaudeCodeStore(keychain: keychain, claudeJsonURL: dir.appendingPathComponent(".claude.json"))
    let profiles = ProfileStore(keychain: keychain, directoryURL: dir)
    let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
    let engine = SwitchEngine(store: store, profiles: profiles, defaults: defaults)
    for (uuid, token) in [("uA", "A"), ("uB", "B")] {
        let identity = try AccountIdentity(oauthAccountJSON: Data("""
        {"accountUuid": "\(uuid)", "emailAddress": "\(uuid)@ejemplo.com"}
        """.utf8))
        let credentials = try OAuthCredentials(claudeAiOauthJSON: Data("""
        {"accessToken": "acceso-secreto-\(token)", "refreshToken": "renovar-secreto-\(token)", "expiresAt": 2}
        """.utf8))
        try profiles.saveProfile(identity: identity, credentials: credentials)
    }
    let servidor = LocalAPIServer(
        directoryURL: dir, handler: AtiendeConMotor(engine: engine, profiles: profiles), trust: try confiaEnLasPruebas()
    )
    try servidor.start()
    defer { servidor.stop() }
    let cliente = try Cliente(servidor.socketURL)
    func guardado() throws -> AccountProfile? { try profiles.loadProfiles().first { $0.id == "uB" } }

    // En la API, de 0 a 1; en profiles.json, de 0 a 100, como siempre.
    let puestos = try #require(cliente.pide(#"{"id": 1, "op": "caps", "account": "uB", "fiveHour": 0.6, "weekly": 0.7}"#))
    #expect(puestos["result"] as? [String: Double] == ["fiveHour": 0.6, "weekly": 0.7])
    #expect(try guardado()?.sharedFiveHourCap == 60)
    #expect(try guardado()?.sharedWeeklyCap == 70)
    let estado = try #require(cliente.pide(#"{"id": 2, "op": "state"}"#)?["result"] as? [String: Any])
    let cuentas = try #require(estado["accounts"] as? [[String: Any]])
    #expect(cuentas.first { $0["id"] as? String == "uB" }?["sharedCaps"] as? [String: Double] == ["fiveHour": 0.6, "weekly": 0.7])
    #expect(cuentas.first { $0["id"] as? String == "uA" }?["sharedCaps"] == nil)

    // Sin ninguno, deja de compartirse.
    let quitados = try #require(cliente.pide(#"{"id": 3, "op": "caps", "account": "uB"}"#))
    #expect((quitados["result"] as? [String: Any])?.isEmpty == true)
    #expect(try guardado()?.sharedFiveHourCap == nil)
    #expect(try guardado()?.sharedWeeklyCap == nil)

    // Lo que el panel no deja hacer no se guarda.
    #expect(cliente.pide(#"{"id": 4, "op": "caps", "account": "nadie", "fiveHour": 0.6, "weekly": 0.6}"#)?["error"] as? String == "notFound")
    // La 10 los manda en tanto por ciento, y no de 0 a 1: serían un 6000 % y un 7000 %.
    for (id, topes) in [(5, #""fiveHour": 0.05, "weekly": 0.6"#), (6, #""fiveHour": 0.62, "weekly": 0.6"#),
                        (7, #""weekly": 0.6"#), (8, #""fiveHour": 0.6, "weekly": 1"#), (10, #""fiveHour": 60, "weekly": 70"#)] {
        #expect(cliente.pide("{\"id\": \(id), \"op\": \"caps\", \"account\": \"uB\", \(topes)}")?["error"] as? String == "badRequest")
    }
    #expect(cliente.pide(#"{"id": 9, "op": "caps", "fiveHour": 0.6, "weekly": 0.6}"#)?["error"] as? String == "badRequest")
    #expect(try guardado()?.sharedWeeklyCap == nil)
    #expect(!cliente.cruda.contains("secreto"))
}

// MARK: - Quién puede cambiar algo

/// El requisito que cumple la firma de este mismo proceso: con él, sus
/// conexiones pueden cambiar cosas, como Cetro.
private func confiaEnLasPruebas() throws -> LocalAPITrust {
    var propio: SecCode?
    var estatico: SecStaticCode?
    var requisito: SecRequirement?
    var texto: CFString?
    try #require(SecCodeCopySelf([], &propio) == errSecSuccess)
    try #require(SecCodeCopyStaticCode(try #require(propio), [], &estatico) == errSecSuccess)
    try #require(SecCodeCopyDesignatedRequirement(try #require(estatico), [], &requisito) == errSecSuccess)
    try #require(SecRequirementCopyString(try #require(requisito), [], &texto) == errSecSuccess)
    return LocalAPITrust(requirement: try #require(texto) as String)
}

/// Apunta qué cambios le llegan.
private final class ApuntaCambios: LocalAPIHandling, @unchecked Sendable {
    let appVersion = "prueba"
    private let cerrojo = NSLock()
    private var apuntados: [String] = []

    var cambios: [String] { cerrojo.withLock { apuntados } }

    private func apunta(_ cambio: String) { cerrojo.withLock { apuntados.append(cambio) } }

    func state() async -> LocalAPIState { await AtiendeFijo().state() }
    func usage(range: LocalAPIUsageRange, account: String?) async -> LocalAPIUsage {
        await AtiendeFijo().usage(range: range, account: account)
    }
    func history(account: String) async -> LocalAPIHistory? { nil }

    func switchAccount(to profileID: String) async -> Result<String, LocalAPIErrorCode> {
        apunta("switch")
        return .success(profileID)
    }

    func undo() async -> Result<String, LocalAPIErrorCode> {
        apunta("undo")
        return .success("u1")
    }

    func setAutomatic(_ enabled: Bool) async -> Bool {
        apunta("automatic")
        return enabled
    }

    func setSharedCaps(_ caps: LocalAPICaps, account: String) async -> Result<LocalAPICaps, LocalAPIErrorCode> {
        apunta("caps")
        return .success(caps)
    }
}

/// Lo que contesta el servidor a una línea mandada con `nc -U`, como haría
/// cualquier programa del usuario. El tiempo de espera solo evita que un fallo
/// cuelgue los tests.
@HiloDeEspera private func conNC(_ linea: String, en socket: URL) throws -> [String: Any]? {
    let nc = Process()
    nc.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
    nc.arguments = ["-U", socket.path]
    let entrada = Pipe()
    let salida = Pipe()
    nc.standardInput = entrada
    nc.standardOutput = salida
    nc.standardError = FileHandle.nullDevice
    let fin = DispatchSemaphore(value: 0)
    nc.terminationHandler = { _ in fin.signal() }
    try nc.run()
    entrada.fileHandleForWriting.write(Data((linea + "\n").utf8))
    try entrada.fileHandleForWriting.close()
    guard fin.wait(timeout: .now() + 10) == .success else {
        nc.terminate()
        return nil
    }
    let datos = salida.fileHandleForReading.readDataToEndOfFile()
    guard let primera = datos.split(separator: 0x0A).first else { return nil }
    return try JSONSerialization.jsonObject(with: primera) as? [String: Any]
}

@HiloDeEspera @Test func unProgramaSinLaFirmaDeCetroVePeroNoCambiaNada() throws {
    let atiende = ApuntaCambios()
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: atiende)
    try servidor.start()
    defer { servidor.stop() }
    let cliente = try Cliente(servidor.socketURL)

    #expect(cliente.pide(#"{"id": 1, "op": "hello"}"#)?["ok"] as? Bool == true)
    #expect(cliente.pide(#"{"id": 2, "op": "state"}"#)?["ok"] as? Bool == true)
    #expect(cliente.pide(#"{"id": 3, "op": "usage", "range": "day"}"#)?["ok"] as? Bool == true)
    for (id, peticion) in [(4, #""op": "switch", "account": "u2""#), (5, #""op": "undo""#),
                           (6, #""op": "automatic", "enabled": false"#), (7, #""op": "switch""#),
                           (8, #""op": "caps", "account": "u2", "fiveHour": 0.6, "weekly": 0.6"#)] {
        let respuesta = try #require(cliente.pide("{\"id\": \(id), \(peticion)}"))
        #expect(respuesta["id"] as? Int == id)
        #expect(respuesta["ok"] as? Bool == false)
        #expect(respuesta["error"] as? String == "forbidden")
    }
    #expect(atiende.cambios.isEmpty)
}

@HiloDeEspera @Test func otroProgramaConNcNoPuedeCambiarDeCuenta() throws {
    let atiende = ApuntaCambios()
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: atiende)
    try servidor.start()
    defer { servidor.stop() }

    let respuesta = try #require(try conNC(#"{"id": 2, "op": "switch", "account": "u2"}"#, en: servidor.socketURL))
    #expect(respuesta["error"] as? String == "forbidden")
    #expect(try conNC(#"{"id": 3, "op": "automatic", "enabled": false}"#, en: servidor.socketURL)?["error"] as? String
        == "forbidden")
    #expect(try conNC(#"{"id": 4, "op": "state"}"#, en: servidor.socketURL)?["ok"] as? Bool == true)
    #expect(try conNC(#"{"id": 5, "op": "caps", "account": "u2"}"#, en: servidor.socketURL)?["error"] as? String == "forbidden")
    #expect(atiende.cambios.isEmpty)
}

@HiloDeEspera @Test func quienCumpleElRequisitoSiCambia() throws {
    // La firma de nc, que es otro proceso: la comprobación es la de verdad, de un proceso a otro.
    let atiende = ApuntaCambios()
    let trust = LocalAPITrust(requirement: #"identifier "com.apple.nc" and anchor apple"#)
    let servidor = LocalAPIServer(directoryURL: try carpetaTemporal(), handler: atiende, trust: trust)
    try servidor.start()
    defer { servidor.stop() }

    let respuesta = try #require(try conNC(#"{"id": 2, "op": "switch", "account": "u2"}"#, en: servidor.socketURL))
    #expect((respuesta["result"] as? [String: Any])?["active"] as? String == "u2")
    let topes = try #require(try conNC(#"{"id": 3, "op": "caps", "account": "u2", "fiveHour": 0.6, "weekly": 0.7}"#, en: servidor.socketURL))
    #expect(topes["result"] as? [String: Double] == ["fiveHour": 0.6, "weekly": 0.7])
    #expect(atiende.cambios == ["switch", "caps"])
}

@Test func elRequisitoDeCetroEsElDeSuEquipoYSuApp() throws {
    var requisito: SecRequirement?
    #expect(SecRequirementCreateWithString(LocalAPITrust.cetro.requirement as CFString, [], &requisito) == errSecSuccess)
    #expect(LocalAPITrust.cetro.requirement.contains(#"certificate leaf[subject.OU] = "3UJLJZR99P""#))
    #expect(LocalAPITrust.cetro.requirement.contains(#"identifier "com.mlopara.cetro.mac""#))
    #expect(LocalAPITrust.cetro.requirement.contains(#"!(entitlement["com.apple.security.get-task-allow"] exists)"#))
    // Sin saber quién llama, o con un requisito que no se entiende, no.
    #expect(!LocalAPITrust.cetro.allows(nil))
    // Los dos extremos son de este proceso: el token es el suyo.
    var extremos: [Int32] = [0, 0]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &extremos) == 0)
    defer { extremos.forEach { close($0) } }
    let propio = try #require(LocalAPITrust.peer(of: extremos[0]))
    #expect(try confiaEnLasPruebas().allows(propio))
    #expect(!LocalAPITrust.cetro.allows(propio))
    #expect(!LocalAPITrust(requirement: "esto no es un requisito").allows(propio))
}
