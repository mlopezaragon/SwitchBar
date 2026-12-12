import Foundation
import Testing
@testable import SwitchBarCore

// MARK: - Líneas de transcripción de Codex

private let accountID = "acct-0000-1111"
private let threadA = "01a2517e-6a5e-7d52-a7b5-c2955e00d50f"
private let threadB = "01a2517f-2ca3-7331-940b-3264da00d89f"

private func meta(account: String? = accountID, at timestamp: String = "2026-12-07T10:00:00.000Z") -> String {
    let creator = account.map { #","creator_account_id":"\#($0)""# } ?? ""
    return #"{"timestamp":"\#(timestamp)","type":"session_meta","payload":{"id":"x","originator":"Codex Desktop","base_instructions":{"text":"no \"type\":\"token_count\" aquí"}\#(creator)}}"#
}

private func turn(model: String, at timestamp: String = "2026-12-07T10:00:01.000Z") -> String {
    #"{"timestamp":"\#(timestamp)","type":"turn_context","payload":{"turn_id":"t","cwd":"/tmp","model":"\#(model)","effort":"high"}}"#
}

private func tokens(
    at timestamp: String, total: Int, input: Int, cached: Int = 0, output: Int,
    used: Double = 50, resetsAt: Int = 1_797_201_388
) -> String {
    let last = #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"cache_write_input_tokens":0,"output_tokens":\#(output),"reasoning_output_tokens":0,"total_tokens":\#(input + output)}"#
    let sum = #"{"input_tokens":0,"cached_input_tokens":0,"output_tokens":0,"total_tokens":\#(total)}"#
    let limits = #"{"limit_id":"codex","limit_name":null,"primary":{"used_percent":\#(used),"window_minutes":10080,"resets_at":\#(resetsAt)},"secondary":null,"credits":{"has_credits":true,"unlimited":false,"balance":"51121.2532350000"},"plan_type":"prolite","rate_limit_reached_type":null}"#
    return #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":\#(sum),"last_token_usage":\#(last),"model_context_window":258400},"rate_limits":\#(limits)}}"#
}

private func message(_ text: String) -> String {
    #"{"timestamp":"2026-12-07T10:00:02.000Z","type":"response_item","payload":{"type":"message","content":[{"type":"output_text","text":"\#(text)"}]}}"#
}

private final class CodexFixture {
    let home: URL

    init() {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("switchbar-codex-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var scanner: CodexTranscriptScanner { CodexTranscriptScanner(home: home, timeZone: .gmt) }

    func path(_ thread: String, folder: String = "sessions/2026/12/07") -> String {
        "\(folder)/rollout-2026-12-07T10-00-00-\(thread).jsonl"
    }

    func write(_ path: String, _ lines: [String], trailingNewline: Bool = true) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + (trailingNewline ? "\n" : "")).utf8).write(to: url)
    }

    func append(_ path: String, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: home.appendingPathComponent(path))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func touch(_ path: String, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: home.appendingPathComponent(path).path)
    }
}

private func date(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}

private func totals(_ ledger: TokenUsageLedger, account: String? = nil) -> TokenUsageReport {
    TokenUsageReport(ledger: ledger, days: nil, account: account)
}

// MARK: - Precios y nombres

@Test func preciosDeLosModelosDeOpenAI() throws {
    // GPT-6.2 Astra: 8 $ entrada, 0,40 $ en caché, 40 $ salida por millón.
    let counts = TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000)
    let cost = try #require(ModelPricing.cost(of: counts, model: "gpt-6.2-astra"))
    #expect(abs(cost - 48.40) < 1e-9)
    // Más de 272 000 tokens de prompt: entrada y caché al doble, salida a 1,5×.
    let long = try #require(ModelPricing.cost(of: counts, model: "gpt-6.2-astra", variant: .promptOver272K))
    #expect(abs(long - (16 + 0.80 + 60)) < 1e-9)
    // GPT-6.3 Astra cuesta lo mismo que GPT-6.2 Astra, también en contexto largo.
    #expect(ModelPricing.cost(of: counts, model: "gpt-6.3-astra") == cost)
    #expect(ModelPricing.cost(of: counts, model: "gpt-6.3-astra", variant: .promptOver272K) == long)
    #expect(ModelPricing.cost(of: TokenCounts(input: 1_000_000), model: "gpt-6.1-terra") == 1)
    // La marca de contexto largo de OpenAI no toca a los modelos de Claude.
    #expect(ModelPricing.cost(of: TokenCounts(input: 1_000_000), model: "claude-opus-5-5", variant: .promptOver272K) == 4)
    #expect(ModelPricing.cost(of: counts, model: "codex") == nil)
}

@Test func preciosDeGPT56YDelRevisorDeCodex() throws {
    let counts = TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000)
    // GPT-5.6 Sol, Terra y Luna: entrada, caché y salida por millón.
    #expect(abs(try #require(ModelPricing.cost(of: counts, model: "gpt-5.6-sol")) - (5 + 0.50 + 30)) < 1e-9)
    #expect(abs(try #require(ModelPricing.cost(of: counts, model: "gpt-5.6-terra")) - (2 + 0.20 + 12)) < 1e-9)
    let luna = try #require(ModelPricing.cost(of: counts, model: "gpt-5.6-luna"))
    #expect(abs(luna - (0.20 + 0.02 + 1.20)) < 1e-9)
    // También tienen tarifa de contexto largo: 2× entrada y caché, 1,5× salida.
    let long = try #require(ModelPricing.cost(of: counts, model: "gpt-5.6-sol", variant: .promptOver272K))
    #expect(abs(long - (10 + 1 + 45)) < 1e-9)
    // La escritura de caché de 30 min cuesta 1,25× la entrada: 6,25 $ en Sol.
    let write = try #require(ModelPricing.cost(of: TokenCounts(cacheWrite5m: 1_000_000), model: "gpt-5.6-sol"))
    #expect(abs(write - 6.25) < 1e-9)
    // GPT-5.3 Codex no tiene tarifa de contexto largo.
    #expect(ModelPricing.cost(of: TokenCounts(input: 1_000_000), model: "gpt-5.3-codex", variant: .promptOver272K) == 1.75)
    // El revisor automático se cobra como GPT-5.6 Luna.
    #expect(ModelPricing.cost(of: counts, model: "codex-auto-review") == luna)
    #expect(ModelPricing.cost(of: counts, model: "codex-auto-review", variant: .promptOver272K)
        == ModelPricing.cost(of: counts, model: "gpt-5.6-luna", variant: .promptOver272K))
}

@Test func nombresDeLosModelosDeOpenAI() {
    #expect(ModelPricing.displayName("gpt-6.2-astra") == "GPT-6.2 Astra")
    #expect(ModelPricing.displayName("gpt-6.3-astra") == "GPT-6.3 Astra")
    #expect(ModelPricing.displayName("gpt-5.6-luna") == "GPT-5.6 Luna")
    #expect(ModelPricing.displayName("codex-auto-review") == "Codex Auto Review")
    #expect(ModelPricing.displayName("codex") == "Codex")
    #expect(ModelPricing.displayName("gpt-6-astra-2026-09-03") == "GPT-6 Astra")
    #expect(ModelPricing.displayName("gpt-5.3-codex") == "GPT-5.3 Codex")
    #expect(ModelPricing.canonicalID("gpt-6-astra-2026-09-03") == "gpt-6-astra")
    #expect(CodexUsage.planDisplayName("prolite") == "Pro Lite")
    #expect(CodexUsage.planDisplayName("plus") == "Plus")
    #expect(CodexUsage.planDisplayName("enterprise_trial") == "Enterprise Trial")
}

// MARK: - Límites

@Test func losLimitesSalenDelUltimoEvento() throws {
    let line = Data(tokens(at: "2026-12-07T22:35:05.897Z", total: 10, input: 5, output: 5, used: 51).utf8)
    let limits = try #require(CodexLimits.parse(line: line))
    #expect(limits.windows.count == 1)
    #expect(limits.windows[0].usedPercent == 51)
    #expect(limits.windows[0].isWeekly)
    #expect(limits.windows[0].resetsAt == Date(timeIntervalSince1970: 1_797_201_388))
    #expect(limits.planType == "prolite")
    #expect(limits.credits == .init(hasCredits: true, unlimited: false, balance: 51_121.253235))
    #expect(!limits.limitReached)
    #expect(abs(limits.observedAt.timeIntervalSince(date("2026-12-07T22:35:05Z")) - 0.897) < 0.001)

    // Pasado el reinicio, la ventana está a cero y sin hora conocida.
    let later = limits.current(at: Date(timeIntervalSince1970: 1_797_201_400))
    #expect(later.windows[0].usedPercent == 0)
    #expect(later.windows[0].resetsAt == nil)
    #expect(limits.current(at: limits.observedAt) == limits)
}

@Test func limitesDeCodexAnteriorYDeOtrosLimites() throws {
    // Codex anterior: segundos que faltaban y dos ventanas, de 5 h y semanal.
    let old = #"{"timestamp":"2026-10-01T10:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"primary":{"used_percent":12.5,"window_minutes":300,"resets_in_seconds":3600},"secondary":{"used_percent":40,"window_minutes":10080,"resets_in_seconds":86400},"rate_limit_reached_type":"primary"}}}"#
    let limits = try #require(CodexLimits.parse(line: Data(old.utf8)))
    #expect(limits.windows.map(\.windowMinutes) == [300, 10_080])
    #expect(limits.windows[0].resetsAt == date("2026-10-01T11:00:00Z"))
    #expect(limits.mostUsed?.usedPercent == 40)
    #expect(limits.limitReached)
    #expect(limits.credits == nil)

    let other = #"{"timestamp":"2026-10-01T10:00:00.000Z","payload":{"rate_limits":{"limit_id":"otro","primary":{"used_percent":1,"window_minutes":300}}}}"#
    #expect(CodexLimits.parse(line: Data(other.utf8)) == nil)
    let empty = #"{"timestamp":"2026-10-01T10:00:00.000Z","payload":{"rate_limits":{"primary":null,"secondary":null}}}"#
    #expect(CodexLimits.parse(line: Data(empty.utf8)) == nil)
}

@Test func soloSeInterpretanLineasCompletas() throws {
    let first = tokens(at: "2026-12-07T10:00:00.000Z", total: 10, input: 5, output: 5, used: 10)
    let second = tokens(at: "2026-12-07T11:00:00.000Z", total: 20, input: 5, output: 5, used: 20)
    // La última línea está a medio escribir: vale la anterior.
    let text = first + "\n" + String(second.prefix(200))
    let limits = try #require(CodexLimitsReader.lastLimits(in: Array(text.utf8), startsAtLineBoundary: true))
    #expect(limits.windows[0].usedPercent == 10)
    // Un trozo que empieza a mitad de línea no se interpreta.
    let cut = Array((String(first.dropFirst(10)) + "\n").utf8)
    #expect(CodexLimitsReader.lastLimits(in: cut, startsAtLineBoundary: false) == nil)
}

@Test func elLectorBuscaElUltimoUsoEntreLosHilos() throws {
    let fixture = CodexFixture()
    let older = fixture.path(threadA)
    let newer = fixture.path(threadB, folder: "sessions/2026/12/06")
    try fixture.write(older, [
        meta(account: "acct-viejo"),
        tokens(at: "2026-12-07T09:00:00.000Z", total: 10, input: 5, output: 5, used: 30)
    ])
    // El hilo más reciente se creó antes pero se escribió después; detrás
    // de su último evento con límites hay líneas largas sin ellos.
    try fixture.write(newer, [
        meta(),
        tokens(at: "2026-12-07T10:00:00.000Z", total: 10, input: 5, output: 5, used: 44)
    ] + Array(repeating: message(String(repeating: "x", count: 100_000)), count: 5))
    try fixture.touch(older, date("2026-12-07T09:00:01Z"))
    try fixture.touch(newer, date("2026-12-07T10:00:05Z"))

    let reader = CodexLimitsReader(home: fixture.home)
    #expect(reader.isInstalled)
    let limits = try #require(reader.latest())
    #expect(limits.windows[0].usedPercent == 44)
    #expect(limits.accountID == accountID)
    #expect(CodexLimitsReader(home: fixture.home.appendingPathComponent("nada")).latest() == nil)
}

@Test func laCuentaSaleDelIDTokenSinGuardarTokens() throws {
    func segment(_ object: [String: Any]) throws -> String {
        try JSONSerialization.data(withJSONObject: object).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    let token = try [
        segment(["alg": "RS256"]),
        segment([
            "email": "persona@example.com",
            "https://api.openai.com/auth": ["chatgpt_account_id": accountID, "chatgpt_plan_type": "pro"]
        ]),
        "firma"
    ].joined(separator: ".")
    let account = try #require(CodexAccount.fromIDToken(token))
    #expect(account == CodexAccount(accountID: accountID, email: "persona@example.com", planType: "pro"))
    #expect(CodexAccount.fromIDToken("no.es-un-token") == nil)

    let fixture = CodexFixture()
    try Data(#"{"auth_mode":"chatgpt","OPENAI_API_KEY":null,"tokens":{"id_token":"\#(token)","access_token":"secreto"}}"#.utf8)
        .write(to: fixture.home.appendingPathComponent("auth.json"))
    #expect(CodexAccount.current(home: fixture.home)?.email == "persona@example.com")
}

// MARK: - Consumo

@Test func cuentaCadaRespuestaConSuModeloYSuCuenta() throws {
    let fixture = CodexFixture()
    try fixture.write(fixture.path(threadA), [
        meta(),
        turn(model: "gpt-6.2-astra"),
        message("una respuesta"),
        tokens(at: "2026-12-07T10:00:03.000Z", total: 1_100, input: 1_000, cached: 800, output: 100),
        // Codex repite a veces el evento: mismo acumulado, no se cuenta.
        tokens(at: "2026-12-07T10:00:04.000Z", total: 1_100, input: 1_000, cached: 800, output: 100),
        turn(model: "gpt-6.1-terra", at: "2026-12-07T10:05:00.000Z"),
        tokens(at: "2026-12-07T10:05:03.000Z", total: 3_300, input: 2_000, cached: 0, output: 200)
    ])
    var ledger = TokenUsageLedger()
    #expect(fixture.scanner.scan(into: &ledger, now: date("2026-12-07T12:00:00Z")))

    let report = totals(ledger)
    #expect(report.total.counts.messages == 2)
    #expect(report.total.counts.input == 200 + 2_000)
    #expect(report.total.counts.cacheRead == 800)
    #expect(report.total.counts.output == 300)
    #expect(Set(report.byModel.map(\.id)) == ["gpt-6.2-astra", "gpt-6.1-terra"])
    #expect(report.byAccount.map(\.id) == [CodexUsage.accountKey(accountID)])
    #expect(report.total.unpricedTokens == 0)
    let astra: Double = 200 * 8 + 800 * 0.40 + 100 * 40
    let terra: Double = 2_000 * 1 + 200 * 5
    let expected = (astra + terra) / 1_000_000
    #expect(abs(report.total.cost - expected) < 1e-12)
}

@Test func unHiloRetomadoOtroDiaNoRepiteLaUltimaRespuesta() throws {
    let fixture = CodexFixture()
    let path = fixture.path(threadA)
    try fixture.write(path, [
        meta(),
        turn(model: "gpt-6.2-astra"),
        tokens(at: "2026-12-04T23:50:00.000Z", total: 2_490_460, input: 37_000, output: 793)
    ])
    var ledger = TokenUsageLedger()
    let scanner = fixture.scanner
    scanner.scan(into: &ledger, now: date("2026-12-04T23:55:00Z"))
    // Al retomarlo pasada la medianoche, Codex escribe de nuevo el último
    // evento (caso real del 5 de diciembre) y después sigue.
    try fixture.append(path, [
        tokens(at: "2026-12-05T09:00:00.000Z", total: 2_490_460, input: 37_000, output: 793),
        tokens(at: "2026-12-05T09:01:00.000Z", total: 2_530_000, input: 39_000, output: 540)
    ].joined(separator: "\n") + "\n")
    scanner.scan(into: &ledger, now: date("2026-12-05T09:02:00Z"))
    #expect(totals(ledger).total.counts.messages == 2)
    #expect(totals(ledger).byDay.map(\.totals.counts.messages) == [1, 1])
}

@Test func laLecturaDeCodexEsIncrementalYRecuerdaElModelo() throws {
    let fixture = CodexFixture()
    let path = fixture.path(threadA)
    try fixture.write(path, [
        meta(),
        turn(model: "gpt-6.2-astra"),
        tokens(at: "2026-12-07T10:00:03.000Z", total: 100, input: 90, output: 10)
    ])
    var ledger = TokenUsageLedger()
    let scanner = fixture.scanner
    scanner.scan(into: &ledger, now: date("2026-12-07T10:01:00Z"))
    #expect(!scanner.scan(into: &ledger, now: date("2026-12-07T10:02:00Z")))

    // Lo nuevo llega sin `turn_context` ni `session_meta` delante: el modelo y
    // la cuenta salen de lo recordado. Una línea a medias espera.
    let next = tokens(at: "2026-12-07T10:03:00.000Z", total: 300, input: 150, output: 50)
    try fixture.append(path, String(next.prefix(100)))
    scanner.scan(into: &ledger, now: date("2026-12-07T10:04:00Z"))
    #expect(totals(ledger).total.counts.messages == 1)
    try fixture.append(path, String(next.dropFirst(100)) + "\n")
    scanner.scan(into: &ledger, now: date("2026-12-07T10:05:00Z"))
    let report = totals(ledger)
    #expect(report.total.counts.messages == 2)
    #expect(report.byModel.map(\.id) == ["gpt-6.2-astra"])
    #expect(report.byAccount.map(\.id) == [CodexUsage.accountKey(accountID)])

    // Y sobrevive a guardar y recuperar el registro.
    let store = TokenUsageStore(directoryURL: fixture.home.appendingPathComponent("support"), name: "codex-usage")
    try store.save(ledger)
    var restored = store.load()
    #expect(restored.sessionOwners[threadA]?.model == "gpt-6.2-astra")
    #expect(restored.sessionOwners[threadA]?.lastTotal == 300)
    try fixture.append(path, tokens(at: "2026-12-07T10:06:00.000Z", total: 300, input: 150, output: 50) + "\n")
    try fixture.append(path, tokens(at: "2026-12-07T10:07:00.000Z", total: 400, input: 90, output: 10) + "\n")
    scanner.scan(into: &restored, now: date("2026-12-07T10:08:00Z"))
    #expect(totals(restored).total.counts.messages == 3)
    #expect(totals(restored).byModel.map(\.id) == ["gpt-6.2-astra"])
}

@Test func archivarUnHiloNoLoCuentaDosVeces() throws {
    let fixture = CodexFixture()
    let active = fixture.path(threadA)
    let lines = [
        meta(),
        turn(model: "gpt-6.2-astra"),
        tokens(at: "2026-11-20T10:00:00.000Z", total: 100, input: 90, output: 10),
        tokens(at: "2026-12-07T10:00:00.000Z", total: 200, input: 90, output: 10)
    ]
    try fixture.write(active, lines)
    var ledger = TokenUsageLedger()
    let scanner = fixture.scanner
    scanner.scan(into: &ledger, now: date("2026-12-07T11:00:00Z"))
    #expect(totals(ledger).total.counts.messages == 2)

    // Codex lo mueve a archived_sessions: otra ruta, mismo hilo.
    try FileManager.default.removeItem(at: fixture.home.appendingPathComponent(active))
    try fixture.write(fixture.path(threadA, folder: "archived_sessions"), lines)
    scanner.scan(into: &ledger, now: date("2026-12-07T12:00:00Z"))
    #expect(totals(ledger).total.counts.messages == 2)
    #expect(ledger.files.keys.allSatisfy { $0.hasPrefix("archived_sessions/") })
}

@Test func unHiloBifurcadoSoloCuentaLoSuyo() throws {
    let fixture = CodexFixture()
    // El hilo bifurcado arranca con el acumulado del original: solo cuenta
    // la respuesta de cada evento, no el acumulado.
    try fixture.write(fixture.path(threadB), [
        meta(),
        turn(model: "gpt-6.2-astra"),
        tokens(at: "2026-12-07T10:00:00.000Z", total: 40_050_214, input: 115_000, output: 977)
    ])
    // Sin modelo ni cuenta conocidos: se cuenta igualmente, sin precio.
    try fixture.write(fixture.path(threadA), [
        tokens(at: "2026-12-07T10:00:00.000Z", total: 500, input: 400, output: 100)
    ])
    var ledger = TokenUsageLedger()
    fixture.scanner.scan(into: &ledger, now: date("2026-12-07T11:00:00Z"))
    let report = totals(ledger)
    #expect(report.total.counts.total == 115_977 + 500)
    #expect(report.total.unpricedTokens == 500)
    #expect(Set(report.byAccount.map(\.id)) == [CodexUsage.accountKey(accountID), "codex"])
}

@Test func elContextoLargoSeCobraAparte() throws {
    let fixture = CodexFixture()
    try fixture.write(fixture.path(threadA), [
        meta(),
        turn(model: "gpt-6.2-astra"),
        tokens(at: "2026-12-07T10:00:00.000Z", total: 300_000, input: 300_000, cached: 0, output: 0)
    ])
    var ledger = TokenUsageLedger()
    fixture.scanner.scan(into: &ledger, now: date("2026-12-07T11:00:00Z"))
    #expect(ledger.buckets.keys.allSatisfy { $0.variant == .promptOver272K })
    #expect(abs(totals(ledger).total.cost - 300_000 * 16 / 1_000_000) < 1e-9)
}

@Test func sinCodexNoHayNadaQueLeer() {
    let fixture = CodexFixture()
    #expect(!fixture.scanner.hasTranscripts)
    #expect(!CodexLimitsReader(home: fixture.home).isInstalled)
    var ledger = TokenUsageLedger()
    #expect(!fixture.scanner.scan(into: &ledger, now: date("2026-12-07T11:00:00Z")))
    #expect(ledger.buckets.isEmpty)
}

@Test func losRegistrosSeSumanParaMostrarlos() {
    var claude = TokenUsageLedger()
    claude.add(TokenCounts(input: 10, messages: 1), to: UsageBucketKey(day: 1, account: "a", model: "claude-opus-5-5", variant: []))
    var codex = TokenUsageLedger()
    codex.add(TokenCounts(input: 5, messages: 1), to: UsageBucketKey(day: 1, account: "codex:x", model: "gpt-6.2-astra", variant: []))
    codex.add(TokenCounts(input: 1, messages: 1), to: UsageBucketKey(day: 1, account: "a", model: "claude-opus-5-5", variant: []))
    codex.lastScanAt = Date(timeIntervalSince1970: 100)
    let combined = TokenUsageLedger.combining([claude, codex])
    #expect(combined.buckets.count == 2)
    #expect(combined.buckets[UsageBucketKey(day: 1, account: "a", model: "claude-opus-5-5", variant: [])]?.input == 11)
    #expect(combined.lastScanAt == Date(timeIntervalSince1970: 100))
    #expect(TokenUsageLedger.combining([claude]) == claude)
    #expect(CodexUsage.isAccountKey("codex:x") && CodexUsage.isAccountKey("codex"))
    #expect(!CodexUsage.isAccountKey("aaaaaaaa-0000/orga"))
    #expect(CodexUsage.accountID(fromKey: "codex:x") == "x")
}

@Test func elRegistroAntiguoSigueCargando() throws {
    // Un token-usage.json de la 1.7 tiene dos valores por sesión.
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("switchbar-old-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let json = #"{"version":1,"lastScanAt":1000,"buckets":[],"files":{},"owners":{"s1":["cuenta","2026-11-16"]}}"#
    try Data(json.utf8).write(to: directory.appendingPathComponent("token-usage.json"))
    let ledger = TokenUsageStore(directoryURL: directory).load()
    #expect(ledger.sessionOwners["s1"]?.account == "cuenta")
    #expect(ledger.sessionOwners["s1"]?.model == nil)
    #expect(ledger.sessionOwners["s1"]?.lastTotal == nil)
}
