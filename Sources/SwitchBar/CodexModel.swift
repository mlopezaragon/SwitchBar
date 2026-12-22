import Foundation
import SwitchBarCore

/// Límites de Codex para el panel. Se leen del disco (el final de la última
/// transcripción, unos KB) cada minuto y al abrir el panel; para esto nunca
/// se pregunta a OpenAI ni se usan los tokens de Codex. La renovación de la
/// suscripción, opcional, la pide `SubscriptionsModel`.
@MainActor
@Observable
final class CodexModel {
    static let shared = CodexModel()

    /// Últimos límites que Codex anotó en este Mac.
    private(set) var limits: CodexLimits?
    /// Cuenta con la que Codex tiene sesión iniciada.
    private(set) var account: CodexAccount?
    /// Hay transcripciones de Codex en el Mac: sin ellas no se ofrece nada.
    private(set) var isInstalled = false

    /// Preferencia «Mostrar Codex»: tarjeta del panel y consumo.
    var includeCodex: Bool {
        didSet {
            guard includeCodex != oldValue else { return }
            preferences.includeCodex = includeCodex
            refresh()
            TokenUsageModel.shared.codexInclusionChanged()
        }
    }

    @ObservationIgnored private let preferences = AppPreferences()
    @ObservationIgnored private let reader = CodexLimitsReader()
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var isReading = false

    private static let interval: Duration = .seconds(60)

    init() {
        includeCodex = preferences.includeCodex
    }

    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    /// Lectura silenciosa: sin indicadores, tarda milisegundos.
    func refresh() {
        guard !isReading else { return }
        isReading = true
        let reader = self.reader
        let include = includeCodex
        Task {
            let result = await Task.detached(priority: .utility) {
                () -> (installed: Bool, limits: CodexLimits?, account: CodexAccount?) in
                let installed = reader.isInstalled
                guard include, installed else { return (installed, nil, nil) }
                return (installed, reader.latest(), CodexAccount.current())
            }.value
            isReading = false
            if result.installed != isInstalled { isInstalled = result.installed }
            if result.limits != limits { limits = result.limits }
            if result.account != account { account = result.account }
        }
    }

    /// Lo que enseña el panel: nada si el usuario lo ha desactivado.
    var visibleLimits: CodexLimits? {
        includeCodex ? limits : nil
    }

    /// El correo de la cuenta de los límites: solo si es la misma con la que
    /// Codex tiene ahora la sesión (tras cambiar de cuenta en Codex, los
    /// últimos límites vistos aún son de la anterior).
    var limitsEmail: String? {
        guard let account, let email = account.email else { return nil }
        guard let owner = limits?.accountID else { return email }
        return owner == account.accountID ? email : nil
    }

    /// El correo de una clave `codex:…` del registro de consumo.
    func email(forUsageKey key: String) -> String? {
        guard let account, let id = CodexUsage.accountID(fromKey: key), id == account.accountID else { return nil }
        return account.email
    }
}
