import Foundation
import os

/// API local de SwitchBar: otro programa del mismo usuario en este Mac (Cetro,
/// por ejemplo) puede ver las cuentas y el consumo, cambiar de cuenta,
/// deshacer, encender o apagar el cambio automático y cambiar tu parte de
/// una cuenta compartida.
///
/// Va por un socket Unix dentro de la carpeta de datos (ver
/// `LocalAPIServer`), con un mensaje JSON por línea. Una petición lleva `id`
/// y `op`; la respuesta repite el `id` con `ok` y `result`, o con `error` y
/// un código fijo (`LocalAPIErrorCode`), nunca un texto traducido. Tras
/// `watch`, el servidor manda además avisos sin `id` cuando algo cambia.
///
/// Solo sale lo que ya se ve en el panel: nunca tokens, credenciales ni
/// correos. Cambiar, deshacer y los topes de una cuenta compartida pasan por
/// los mismos caminos que el panel, con sus mismas comprobaciones, y solo los
/// puede pedir una app cuya firma cumpla `LocalAPITrust`.
public enum LocalAPI {
    /// Versión del protocolo. Se sube solo si un cliente de antes pudiera
    /// entender mal una respuesta; un campo nuevo no la sube.
    public static let version = 1
    public static let socketName = "api.sock"
    /// Las peticiones reales ocupan unos cientos de bytes.
    static let maxRequestBytes = 64 << 10
}

extension Diagnostics {
    /// Conexiones y peticiones de la API local. Sin contenido.
    public static let localAPI = Logger(
        subsystem: "com.mlopara.ClaudeSwitch",
        category: "local-api"
    )
}

/// Motivo de una petición rechazada.
public enum LocalAPIErrorCode: String, Codable, Sendable, Equatable, Error {
    /// La línea no es JSON o le falta un campo.
    case badRequest
    /// Operación que esta versión no conoce: el cliente es más nuevo.
    case unknownOp
    /// Petición demasiado larga. Se cierra la conexión.
    case tooLarge
    /// No hay ninguna cuenta guardada con ese identificador.
    case notFound
    /// La cuenta tiene que volver a iniciar sesión antes de usarla.
    case needsLogin
    /// Ya hay un cambio de cuenta en marcha.
    case busy
    case nothingToUndo
    /// SwitchBar lo intentó y no pudo: el panel dice el motivo.
    case failed
    /// Quien llama puede ver, pero no cambiar nada: su firma no cumple
    /// `LocalAPITrust`.
    case forbidden
}

/// Tu parte de una cuenta compartida: hasta dónde de cada límite la trata
/// SwitchBar como tuya, de 0 a 1 como los demás porcentajes de la API, y el
/// resto queda para la otra persona. Sin ninguno, la cuenta no se comparte.
public struct LocalAPICaps: Codable, Sendable, Equatable {
    public var fiveHour: Double?
    public var weekly: Double?

    public init(fiveHour: Double?, weekly: Double?) {
        self.fiveHour = fiveHour
        self.weekly = weekly
    }

    /// Los de un perfil, que los guarda de 0 a 100, si la cuenta se comparte.
    public init?(profile: AccountProfile) {
        guard profile.sharedFiveHourCap != nil || profile.sharedWeeklyCap != nil else { return nil }
        self.init(fiveHour: profile.sharedFiveHourCap.map { $0 / 100 }, weekly: profile.sharedWeeklyCap.map { $0 / 100 })
    }

    /// Lo que deja el panel: los dos o ninguno, cada uno del 10 al 95 % y de
    /// 5 en 5, como sus deslizadores.
    public var isValid: Bool {
        switch (fiveHour, weekly) {
        case (nil, nil): true
        case let (fiveHour?, weekly?): Self.isStep(fiveHour) && Self.isStep(weekly)
        default: false
        }
    }

    /// De 0 a 100, como los guarda el perfil y los enseña el panel.
    public var percents: (fiveHour: Double?, weekly: Double?) {
        (fiveHour.map(Self.percent), weekly.map(Self.percent))
    }

    private static func percent(_ fraction: Double) -> Double {
        (fraction * 100).rounded()
    }

    /// Un paso del deslizador. Sin el margen, 0,7 sería 70,000000000000014.
    private static func isStep(_ fraction: Double) -> Bool {
        let percent = percent(fraction)
        return abs(fraction * 100 - percent) < 0.001 && (10...95).contains(percent)
            && percent.truncatingRemainder(dividingBy: 5) == 0
    }
}

/// Periodo del consumo, contado en días naturales del Mac hasta hoy.
public enum LocalAPIUsageRange: String, Codable, Sendable, CaseIterable {
    /// Solo hoy.
    case day
    /// Hoy y los seis días anteriores.
    case week
    /// Hoy y los veintinueve días anteriores.
    case month
    /// Desde el primer día que guarda el registro hasta hoy. Sin nada guardado, solo hoy.
    case all

    /// Días incluidos, en la numeración de `LocalDay`.
    /// - Parameter first: el primer día del registro, para `all`.
    public func days(today: Int32, first: Int32? = nil) -> ClosedRange<Int32> {
        switch self {
        case .day: today...today
        case .week: (today - 6)...today
        case .month: (today - 29)...today
        case .all: min(first ?? today, today)...today
        }
    }
}

/// Qué hacer con un `switch` o un `undo` según cómo está el panel.
///
/// Que haya otro cambio en marcha se mira lo primero: hasta que termina, la
/// cuenta que consta como activa es la que está a punto de dejar de serlo.
public enum LocalAPIAction: Sendable, Equatable {
    case start
    /// La cuenta pedida ya es la activa.
    case nothingToDo
    case refuse(LocalAPIErrorCode)

    public static func forSwitch(to profile: AccountProfile?, activeID: String?, isSwitching: Bool) -> Self {
        guard !isSwitching else { return .refuse(.busy) }
        guard let profile else { return .refuse(.notFound) }
        guard profile.id != activeID else { return .nothingToDo }
        // En el panel, una cuenta que pide entrar abre el login en vez de cambiar.
        return profile.needsLogin ? .refuse(.needsLogin) : .start
    }

    public static func forUndo(canUndo: Bool, isSwitching: Bool) -> Self {
        guard !isSwitching else { return .refuse(.busy) }
        return canUndo ? .start : .refuse(.nothingToUndo)
    }
}

public struct LocalAPIRequest: Codable, Sendable, Equatable {
    public var id: Int
    /// Se guarda como texto para poder contestar `unknownOp` a una operación
    /// nueva en vez de dar la línea entera por mala.
    public var op: String
    public var account: String?
    public var range: LocalAPIUsageRange?
    public var enabled: Bool?
    /// `caps`: tu parte de una cuenta compartida, de 0 a 1 de cada límite.
    /// Sin ninguna de las dos, la cuenta deja de compartirse.
    public var fiveHour: Double?
    public var weekly: Double?

    public init(
        id: Int, op: String, account: String? = nil, range: LocalAPIUsageRange? = nil, enabled: Bool? = nil,
        fiveHour: Double? = nil, weekly: Double? = nil
    ) {
        self.id = id
        self.op = op
        self.account = account
        self.range = range
        self.enabled = enabled
        self.fiveHour = fiveHour
        self.weekly = weekly
    }
}

/// Respuesta a `hello`.
public struct LocalAPIHello: Codable, Sendable, Equatable {
    public var api: Int
    public var app: String

    public init(api: Int, app: String) {
        self.api = api
        self.app = app
    }
}

/// Quien atiende las peticiones: la app, con el mismo estado que el panel.
public protocol LocalAPIHandling: Sendable {
    var appVersion: String { get }
    func state() async -> LocalAPIState
    func usage(range: LocalAPIUsageRange, account: String?) async -> LocalAPIUsage
    /// `nil` si no hay ninguna cuenta guardada con ese identificador.
    func history(account: String) async -> LocalAPIHistory?
    /// Devuelve la cuenta activa tras el cambio.
    func switchAccount(to profileID: String) async -> Result<String, LocalAPIErrorCode>
    func undo() async -> Result<String, LocalAPIErrorCode>
    /// Devuelve cómo queda el ajuste.
    func setAutomatic(_ enabled: Bool) async -> Bool
    /// Tu parte de una cuenta compartida, como «Reservar uso para otra
    /// persona» en el panel, con su misma escritura. Devuelve cómo quedan,
    /// leídos otra vez de lo guardado.
    func setSharedCaps(_ caps: LocalAPICaps, account: String) async -> Result<LocalAPICaps, LocalAPIErrorCode>
}

/// Aviso que el servidor manda por su cuenta a quien pidió `watch`.
public enum LocalAPIEvent: Sendable, Equatable {
    /// El estado entero, como lo devuelve `state`.
    case state(LocalAPIState)
    /// El consumo se ha vuelto a leer: quien lo enseñe, que lo pida otra vez.
    case usage(scannedAt: Date?)

    func encoded() -> Data {
        let body: [String: Any]
        switch self {
        case .state(let state):
            body = ["event": "state", "state": LocalAPIEncoding.object(state)]
        case .usage(let scannedAt):
            body = ["event": "usage", "scannedAt": scannedAt.map { $0.timeIntervalSince1970 } ?? NSNull()]
        }
        return LocalAPIEncoding.line(body)
    }
}

/// Convierte una línea de petición en la línea de respuesta.
public struct LocalAPIDispatcher: Sendable {
    public struct Reply: Sendable {
        public var line: Data
        /// Desde ahora la conexión recibe avisos.
        public var startsWatching = false
        /// Después de mandar la respuesta se cierra la conexión.
        public var closesConnection = false
    }

    private let handler: any LocalAPIHandling

    public init(handler: any LocalAPIHandling) {
        self.handler = handler
    }

    /// - Parameter mayChange: si quien llama puede cambiar de cuenta, deshacer,
    ///   tocar el cambio automático y los topes. Solo se pregunta para esas
    ///   operaciones.
    public func reply(to line: Data, mayChange: @Sendable () -> Bool) async -> Reply {
        guard let request = try? JSONDecoder().decode(LocalAPIRequest.self, from: line) else {
            return Reply(line: Self.failure(id: Self.id(in: line), .badRequest))
        }
        let id = request.id
        if ["switch", "undo", "automatic", "caps"].contains(request.op), !mayChange() {
            return Reply(line: Self.failure(id: id, .forbidden))
        }
        switch request.op {
        case "hello":
            return Reply(line: Self.success(id: id, LocalAPIHello(api: LocalAPI.version, app: handler.appVersion)))
        case "state":
            return Reply(line: Self.success(id: id, await handler.state()))
        case "usage":
            guard let range = request.range else { return Reply(line: Self.failure(id: id, .badRequest)) }
            return Reply(line: Self.success(id: id, await handler.usage(range: range, account: request.account)))
        case "history":
            guard let account = request.account else { return Reply(line: Self.failure(id: id, .badRequest)) }
            guard let history = await handler.history(account: account) else {
                return Reply(line: Self.failure(id: id, .notFound))
            }
            return Reply(line: Self.success(id: id, history))
        case "watch":
            return Reply(line: Self.success(id: id, ["watching": true]), startsWatching: true)
        case "switch":
            guard let account = request.account else { return Reply(line: Self.failure(id: id, .badRequest)) }
            return Reply(line: Self.active(id: id, await handler.switchAccount(to: account)))
        case "undo":
            return Reply(line: Self.active(id: id, await handler.undo()))
        case "automatic":
            guard let enabled = request.enabled else { return Reply(line: Self.failure(id: id, .badRequest)) }
            return Reply(line: Self.success(id: id, ["enabled": await handler.setAutomatic(enabled)]))
        case "caps":
            let caps = LocalAPICaps(fiveHour: request.fiveHour, weekly: request.weekly)
            guard let account = request.account, caps.isValid else { return Reply(line: Self.failure(id: id, .badRequest)) }
            switch await handler.setSharedCaps(caps, account: account) {
            case .success(let saved): return Reply(line: Self.success(id: id, saved))
            case .failure(let code): return Reply(line: Self.failure(id: id, code))
            }
        default:
            return Reply(line: Self.failure(id: id, .unknownOp))
        }
    }

    static func tooLarge() -> Reply {
        Reply(line: failure(id: nil, .tooLarge), closesConnection: true)
    }

    private static func active(id: Int, _ result: Result<String, LocalAPIErrorCode>) -> Data {
        switch result {
        case .success(let profileID): success(id: id, ["active": profileID])
        case .failure(let code): failure(id: id, code)
        }
    }

    private static func success(id: Int, _ result: some Encodable) -> Data {
        LocalAPIEncoding.line(["id": id, "ok": true, "result": LocalAPIEncoding.object(result)])
    }

    private static func failure(id: Int?, _ code: LocalAPIErrorCode) -> Data {
        LocalAPIEncoding.line(["id": id ?? NSNull(), "ok": false, "error": code.rawValue])
    }

    /// El `id` de una petición que no se pudo interpretar entera, para que
    /// el cliente sepa a cuál se contesta.
    private static func id(in line: Data) -> Int? {
        let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
        return (object?["id"] as? NSNumber)?.intValue
    }
}

/// Codificación común de las líneas: claves ordenadas y fechas en segundos
/// desde 1970, que cualquier lenguaje lee sin ayuda.
enum LocalAPIEncoding {
    static func object(_ value: some Encodable) -> Any {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(value),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return NSNull()
        }
        return object
    }

    static func line(_ body: [String: Any]) -> Data {
        var data = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data(#"{"ok":false,"error":"failed"}"#.utf8)
        data.append(0x0A)
        return data
    }
}
