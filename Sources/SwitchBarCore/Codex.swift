import Darwin
import Foundation

/// Codex, el agente de programación de OpenAI (CLI y app de escritorio).
///
/// SwitchBar no cambia de cuenta de Codex: lee lo que Codex deja en
/// `~/.codex` (o en `CODEX_HOME`). Solo habla con OpenAI para la fecha de
/// renovación de la suscripción, si el usuario lo activa (ver
/// `ChatGPTSubscriptionAPI`). Cada respuesta del modelo
/// escribe en la transcripción del hilo un evento `token_count` con lo que
/// gastó y con el estado de los límites de la cuenta, de modo que los datos
/// son tan recientes como el último uso de Codex en este Mac.
public enum CodexUsage {
    public static var defaultHome: URL {
        if let custom = ProcessInfo.processInfo.environment["CODEX_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
    }

    /// Carpetas de transcripciones: las de los hilos activos y las archivadas.
    static let transcriptFolders = ["sessions", "archived_sessions"]

    /// Clave de cuenta del uso de Codex en el registro de consumo. No choca con
    /// un `ProfileID` de Claude (UUID o `UUID/UUID`).
    public static func accountKey(_ accountID: String?) -> String {
        guard let accountID, !accountID.isEmpty else { return "codex" }
        return "codex:\(accountID)"
    }

    public static func isAccountKey(_ key: String) -> Bool {
        key == "codex" || key.hasPrefix("codex:")
    }

    /// La cuenta de ChatGPT de una clave de `accountKey`.
    public static func accountID(fromKey key: String) -> String? {
        guard key.hasPrefix("codex:") else { return nil }
        return String(key.dropFirst("codex:".count))
    }

    /// Nombre de un plan de ChatGPT: `prolite` → «Pro Lite».
    public static func planDisplayName(_ plan: String) -> String {
        switch plan.lowercased() {
        case "prolite", "pro_lite", "pro-lite": "Pro Lite"
        case "edu": "Edu"
        default:
            plan.split(whereSeparator: { $0 == "_" || $0 == "-" })
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
    }
}

// MARK: - Límites

/// Una ventana de límite de Codex (la semanal, la de 5 h…).
public struct CodexRateWindow: Sendable, Equatable {
    /// Porcentaje usado, 0–100.
    public var usedPercent: Double
    /// Duración de la ventana; 10 080 = una semana.
    public var windowMinutes: Int?
    public var resetsAt: Date?

    public init(usedPercent: Double, windowMinutes: Int?, resetsAt: Date?) {
        self.usedPercent = usedPercent
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
    }

    public var isWeekly: Bool { (windowMinutes ?? 0) >= 7 * 24 * 60 }
}

/// Estado de los límites de Codex en el último uso que se ve en este Mac.
public struct CodexLimits: Sendable, Equatable {
    public struct Credits: Sendable, Equatable {
        public var hasCredits: Bool
        public var unlimited: Bool
        public var balance: Double?

        public init(hasCredits: Bool, unlimited: Bool, balance: Double?) {
            self.hasCredits = hasCredits
            self.unlimited = unlimited
            self.balance = balance
        }
    }

    /// Ventanas, de la más corta a la más larga.
    public var windows: [CodexRateWindow]
    /// Plan de ChatGPT tal como lo escribe Codex (`plus`, `pro`, `prolite`…).
    public var planType: String?
    public var credits: Credits?
    /// Codex anotó que la cuenta había llegado a un límite.
    public var limitReached: Bool
    /// Momento del evento del que salen estos datos.
    public var observedAt: Date
    /// Cuenta de ChatGPT del hilo en el que se vieron, si Codex la anotó.
    public var accountID: String?

    public init(windows: [CodexRateWindow], planType: String?, credits: Credits?,
                limitReached: Bool, observedAt: Date, accountID: String? = nil) {
        self.windows = windows
        self.planType = planType
        self.credits = credits
        self.limitReached = limitReached
        self.observedAt = observedAt
        self.accountID = accountID
    }

    /// Los datos vistos a una hora posterior: una ventana cuyo reinicio ya
    /// pasó está a cero y aún no se sabe cuándo vuelve a reiniciarse.
    public func current(at now: Date = Date()) -> CodexLimits {
        var copy = self
        var reset = false
        copy.windows = windows.map { window in
            guard let resetsAt = window.resetsAt, resetsAt <= now else { return window }
            reset = true
            return CodexRateWindow(usedPercent: 0, windowMinutes: window.windowMinutes, resetsAt: nil)
        }
        if reset { copy.limitReached = false }
        return copy
    }

    /// La ventana más llena (la que manda).
    public var mostUsed: CodexRateWindow? {
        windows.max { $0.usedPercent < $1.usedPercent }
    }

    /// Interpreta una línea de transcripción con `rate_limits`. `nil` si no
    /// los trae, si son de otro límite que el general de Codex o si no traen
    /// ninguna ventana.
    static func parse(line: Data) -> CodexLimits? {
        guard let entry = try? JSONDecoder().decode(RateLimitsLine.self, from: line),
              let limits = entry.payload?.rate_limits,
              limits.limit_id == nil || limits.limit_id == "codex",
              let epoch = entry.timestamp.flatMap(Timestamp.epoch) else { return nil }
        let observed = Date(timeIntervalSince1970: epoch)
        let windows = [limits.primary, limits.secondary].compactMap { raw -> CodexRateWindow? in
            guard let raw, let used = raw.used_percent else { return nil }
            var resetsAt = raw.resets_at.map { Date(timeIntervalSince1970: $0) }
            // Codex anterior: segundos que faltaban al escribir el evento.
            if resetsAt == nil, let seconds = raw.resets_in_seconds {
                resetsAt = observed.addingTimeInterval(seconds)
            }
            return CodexRateWindow(usedPercent: used, windowMinutes: raw.window_minutes, resetsAt: resetsAt)
        }
        guard !windows.isEmpty else { return nil }
        let credits = limits.credits.map {
            Credits(
                hasCredits: $0.has_credits ?? false,
                unlimited: $0.unlimited ?? false,
                balance: $0.balance?.value
            )
        }
        return CodexLimits(
            windows: windows.sorted { ($0.windowMinutes ?? .max) < ($1.windowMinutes ?? .max) },
            planType: limits.plan_type,
            credits: credits,
            limitReached: limits.rate_limit_reached_type != nil,
            observedAt: observed
        )
    }

    private struct RateLimitsLine: Decodable {
        var timestamp: String?
        var payload: Payload?

        struct Payload: Decodable {
            var rate_limits: RateLimits?
        }

        struct RateLimits: Decodable {
            var limit_id: String?
            var primary: Window?
            var secondary: Window?
            var credits: Credits?
            var plan_type: String?
            var rate_limit_reached_type: String?
        }

        struct Window: Decodable {
            var used_percent: Double?
            var window_minutes: Int?
            var resets_at: Double?
            var resets_in_seconds: Double?
        }

        struct Credits: Decodable {
            var has_credits: Bool?
            var unlimited: Bool?
            var balance: FlexibleNumber?
        }
    }

    /// Codex escribe el saldo como texto (`"51121.25"`); se acepta también
    /// como número.
    private struct FlexibleNumber: Decodable {
        var value: Double?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Double.self) {
                value = number
            } else if let text = try? container.decode(String.self) {
                value = Double(text)
            }
        }
    }
}

/// Busca el estado de los límites más reciente en las transcripciones de
/// Codex. Solo lee el final de los ficheros que se han escrito hace menos
/// tiempo: unos KB, aunque las transcripciones ocupen GB.
public final class CodexLimitsReader: @unchecked Sendable {
    private let home: URL
    private static let marker = Array(#""rate_limits":{"#.utf8)
    /// Ficheros que se miran como mucho: el más reciente casi siempre basta.
    private static let maxFiles = 4
    private static let maxTail = 32 << 20

    public init(home: URL = CodexUsage.defaultHome) {
        self.home = home
    }

    /// Hay datos de Codex en este Mac.
    public var isInstalled: Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent("sessions").path)
    }

    public func latest() -> CodexLimits? {
        let files = TranscriptFile.enumerate(in: home.appendingPathComponent("sessions"), relativeTo: home)
            .sorted { $0.modified > $1.modified }
        var best: CodexLimits?
        for file in files.prefix(Self.maxFiles) {
            // Un fichero no puede tener eventos posteriores a su última escritura.
            if let best, best.observedAt.timeIntervalSince1970 >= file.modified { break }
            let path = home.appendingPathComponent(file.relativePath).path
            guard var found = Self.lastLimits(inFileAt: path) else { continue }
            if best == nil || found.observedAt > best!.observedAt {
                found.accountID = Self.creatorAccountID(inFileAt: path)
                best = found
            }
        }
        return best
    }

    /// La cuenta del hilo, en su primera línea (`session_meta`).
    static func creatorAccountID(inFileAt path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1 << 20),
              let end = head.firstIndex(of: 0x0A),
              let meta = try? JSONDecoder().decode(CodexLineProcessor.MetaLine.self, from: head[..<end]),
              meta.type == "session_meta" else { return nil }
        return meta.payload?.creator_account_id
    }

    /// Lee el fichero desde el final, cada vez un trozo mayor, hasta dar con
    /// la última línea completa que trae límites.
    static func lastLimits(inFileAt path: String) -> CodexLimits? {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        let size = Int(info.st_size)
        guard size > 0 else { return nil }
        var window = min(size, 256 << 10)
        while true {
            let start = size - window
            var buffer = [UInt8](repeating: 0, count: window)
            let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, window, off_t(start)) }
            guard count == window else { return nil }
            if let limits = lastLimits(in: buffer, startsAtLineBoundary: start == 0) {
                return limits
            }
            if window >= size || window >= maxTail { return nil }
            window = min(size, window * 4, maxTail)
        }
    }

    /// Las coincidencias, de la última a la primera. Una línea sin su
    /// principio en el trozo, o sin salto de línea al final (a medio
    /// escribir), no se interpreta.
    static func lastLimits(in buffer: [UInt8], startsAtLineBoundary: Bool) -> CodexLimits? {
        var positions: [Int] = []
        buffer.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            marker.withUnsafeBytes { pattern in
                var offset = 0
                while offset < raw.count,
                      let hit = memmem(base + offset, raw.count - offset, pattern.baseAddress, pattern.count) {
                    let position = base.distance(to: hit)
                    positions.append(position)
                    offset = position + pattern.count
                }
            }
        }
        for position in positions.reversed() {
            var lineStart = position
            while lineStart > 0, buffer[lineStart - 1] != 0x0A { lineStart -= 1 }
            if lineStart == 0, !startsAtLineBoundary { continue }
            guard let lineEnd = buffer[position...].firstIndex(of: 0x0A) else { continue }
            if let limits = CodexLimits.parse(line: Data(buffer[lineStart..<lineEnd])) {
                return limits
            }
        }
        return nil
    }
}

// MARK: - Cuenta

/// La cuenta de ChatGPT con la que Codex tiene sesión iniciada.
public struct CodexAccount: Sendable, Equatable {
    public var accountID: String?
    public var email: String?
    public var planType: String?

    public init(accountID: String?, email: String?, planType: String?) {
        self.accountID = accountID
        self.email = email
        self.planType = planType
    }

    /// Lee `auth.json`. Solo se interpretan los datos públicos del
    /// `id_token` (correo, cuenta y plan); los tokens no se guardan. El de
    /// acceso solo lo usa `CodexSession`, si el usuario activa la consulta
    /// de la renovación. `nil` si Codex no tiene sesión con ChatGPT (p. ej.
    /// clave de API).
    public static func current(home: URL = CodexUsage.defaultHome) -> CodexAccount? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("auth.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let idToken = tokens["id_token"] as? String else { return nil }
        return fromIDToken(idToken)
    }

    static func fromIDToken(_ token: String) -> CodexAccount? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let auth = claims["https://api.openai.com/auth"] as? [String: Any]
        let account = CodexAccount(
            accountID: auth?["chatgpt_account_id"] as? String,
            email: claims["email"] as? String,
            planType: auth?["chatgpt_plan_type"] as? String
        )
        guard account.accountID != nil || account.email != nil else { return nil }
        return account
    }
}

// MARK: - Consumo

/// Lee las transcripciones de Codex (`~/.codex/sessions` y
/// `archived_sessions`) y suma al registro lo que gastó cada respuesta.
///
/// Codex escribe un evento `token_count` tras cada respuesta, con lo gastado
/// en ella (`last_token_usage`) y el acumulado del hilo (`total_token_usage`).
/// A veces repite el evento sin una respuesta nueva (siempre al retomar un
/// hilo, aunque sea otro día): el acumulado no cambia y no se cuenta otra vez. La entrada incluye la parte en caché, que el API
/// cobra aparte, y la salida incluye el razonamiento.
///
/// El modelo y la cuenta no van en cada respuesta: el modelo, al empezar cada
/// turno (`turn_context`), y la cuenta, al principio del hilo
/// (`session_meta`). Se recuerdan por hilo para poder seguir leyendo el
/// fichero por donde se quedó.
public final class CodexTranscriptScanner: @unchecked Sendable {
    let home: URL
    private let timeZone: TimeZone

    public init(home: URL = CodexUsage.defaultHome, timeZone: TimeZone = .current) {
        self.home = home
        self.timeZone = timeZone
    }

    /// Codex ha escrito alguna vez en este Mac. Sin transcripciones no se
    /// lee ni se guarda nada.
    public var hasTranscripts: Bool {
        CodexUsage.transcriptFolders.contains {
            FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path)
        }
    }

    @discardableResult
    public func scan(
        into ledger: inout TokenUsageLedger,
        now: Date = Date(),
        progress: ((TranscriptScanner.Progress) -> Void)? = nil,
        isCancelled: () -> Bool = { false }
    ) -> Bool {
        let candidates = CodexUsage.transcriptFolders.flatMap {
            TranscriptFile.enumerate(in: home.appendingPathComponent($0, isDirectory: true), relativeTo: home)
        }
        var processor = CodexLineProcessor(timeZone: timeZone, today: LocalDay.number(of: now, timeZone: timeZone))
        return TranscriptFile.scan(
            candidates, root: home, into: &ledger, now: now, timeZone: timeZone,
            progress: progress, isCancelled: isCancelled
        ) { file, line, ledger in
            processor.process(line, thread: Self.threadID(of: file.relativePath), ledger: &ledger)
        }
    }

    /// El hilo de una transcripción: `rollout-<fecha>-<UUID>.jsonl`. Sale del
    /// nombre y no de la ruta, que cambia al archivar el hilo.
    static func threadID(of relativePath: String) -> String {
        var name = (relativePath as NSString).lastPathComponent
        if name.hasSuffix(".jsonl") { name.removeLast(".jsonl".count) }
        let uuidLength = 36
        if name.count > uuidLength {
            let tail = String(name.suffix(uuidLength))
            if tail.split(separator: "-").count == 5 { return tail }
        }
        return name
    }
}

struct CodexLineProcessor {
    private static let tokenMarker = Array(#""type":"token_count""#.utf8)
    private static let turnMarker = Array(#""type":"turn_context""#.utf8)
    private static let metaMarker = Array(#""type":"session_meta""#.utf8)
    /// Prompts por encima de esto cuestan más en GPT-6.
    static let longContextThreshold = 272_000
    /// Modelo de las respuestas de un hilo cuyo turno no se ha visto.
    static let unknownModel = "codex"

    private let decoder = JSONDecoder()
    private let timeZone: TimeZone
    private let today: Int32

    init(timeZone: TimeZone, today: Int32) {
        self.timeZone = timeZone
        self.today = today
    }

    mutating func process(_ line: UnsafeRawBufferPointer, thread: String, ledger: inout TokenUsageLedger) {
        if line.count < 16_384, LineProcessor.contains(line, Self.tokenMarker) {
            guard let entry = decode(TokenLine.self, line) else { return }
            record(entry, thread: thread, ledger: &ledger)
        } else if LineProcessor.contains(line, Self.turnMarker) {
            guard let entry = decode(TurnLine.self, line), entry.type == "turn_context",
                  let model = entry.payload?.model, !model.isEmpty else { return }
            var owner = ledger.sessionOwners[thread]
                ?? .init(account: CodexUsage.accountKey(nil), lastSeenDay: today)
            owner.model = model
            owner.lastSeenDay = today
            ledger.sessionOwners[thread] = owner
        } else if LineProcessor.contains(line, Self.metaMarker) {
            guard let entry = decode(MetaLine.self, line), entry.type == "session_meta" else { return }
            var owner = ledger.sessionOwners[thread]
                ?? .init(account: CodexUsage.accountKey(nil), lastSeenDay: today)
            owner.account = CodexUsage.accountKey(entry.payload?.creator_account_id)
            owner.lastSeenDay = today
            ledger.sessionOwners[thread] = owner
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ line: UnsafeRawBufferPointer) -> T? {
        guard let base = line.baseAddress else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        return try? decoder.decode(type, from: data)
    }

    private func record(_ entry: TokenLine, thread: String, ledger: inout TokenUsageLedger) {
        guard entry.payload?.type == "token_count",
              let info = entry.payload?.info,
              let last = info.last_token_usage,
              let total = info.total_token_usage?.total_tokens,
              let epoch = entry.timestamp.flatMap(Timestamp.epoch) else { return }
        if let cover = ledger.keysCoverFrom, epoch < cover { return }
        let day = LocalDay.number(epoch: epoch, timeZone: timeZone)
        // El acumulado del hilo solo crece con cada respuesta: un evento
        // repetido trae el mismo, y la copia de un hilo archivado, también.
        var owner = ledger.sessionOwners[thread]
            ?? .init(account: CodexUsage.accountKey(nil), lastSeenDay: today)
        guard owner.lastTotal != Int64(total),
              let key = LineProcessor.messageKey(id: thread, request: String(total)),
              ledger.markSeenOnAnyDay(key, day: day) else { return }
        owner.lastTotal = Int64(total)
        owner.lastSeenDay = today
        ledger.sessionOwners[thread] = owner

        let input = Int64(max(0, last.input_tokens ?? 0))
        let cached = min(input, Int64(max(0, last.cached_input_tokens ?? 0)))
        let written = min(input - cached, Int64(max(0, last.cache_write_input_tokens ?? 0)))
        var counts = TokenCounts()
        counts.input = input - cached - written
        counts.cacheRead = cached
        counts.cacheWrite5m = written
        counts.output = Int64(max(0, last.output_tokens ?? 0))
        counts.messages = 1
        guard counts.total > 0 else { return }

        var variant: UsageVariant = []
        if input > Self.longContextThreshold { variant.insert(.promptOver272K) }
        ledger.add(counts, to: UsageBucketKey(
            day: day,
            account: owner.account,
            model: owner.model ?? Self.unknownModel,
            variant: variant
        ))
    }

    struct TokenLine: Decodable {
        var timestamp: String?
        var payload: Payload?

        struct Payload: Decodable {
            var type: String?
            var info: Info?
        }

        struct Info: Decodable {
            var total_token_usage: Usage?
            var last_token_usage: Usage?
        }

        struct Usage: Decodable {
            var input_tokens: Int?
            var cached_input_tokens: Int?
            var cache_write_input_tokens: Int?
            var output_tokens: Int?
            var total_tokens: Int?
        }
    }

    struct TurnLine: Decodable {
        var type: String?
        var payload: Payload?

        struct Payload: Decodable {
            var model: String?
        }
    }

    struct MetaLine: Decodable {
        var type: String?
        var payload: Payload?

        struct Payload: Decodable {
            var creator_account_id: String?
        }
    }
}
