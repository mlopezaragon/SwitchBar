import Foundation
import Observation
import SwitchBarCore

/// Atiende la API local (ver `LocalAPI`) con el mismo estado que el panel.
///
/// Cambiar y deshacer llaman a `AppState.switchTo` y `AppState.undo`, los
/// mismos que los botones, así que valen sus mismas comprobaciones: un
/// cambio a la vez, esperar a las renovaciones en curso, reparar un estado a
/// medias. Los avisos salen al cambiar algo que el panel observa, sin sondeos.
@MainActor
final class LocalAPIController {
    static let shared = LocalAPIController()

    private var server: LocalAPIServer?
    private var lastState: LocalAPIState?
    private var lastScanAt: Date?

    func start() {
        guard server == nil else { return }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Nombre histórico del proyecto: ver ProfileStore.vaultService.
        let server = LocalAPIServer(
            directoryURL: support.appendingPathComponent("ClaudeSwitch"),
            handler: LocalAPIHandler()
        )
        do {
            try server.start()
        } catch {
            // Sin API la app funciona igual: solo no la pueden usar otros programas.
            Diagnostics.localAPI.error("Local API not started: \(String(describing: error), privacy: .public)")
            return
        }
        self.server = server
        publishChanges()
    }

    func stop() {
        server?.stop()
        server = nil
    }

    /// Lo que enseña el panel, en el formato de la API.
    static func currentState() -> LocalAPIState {
        let state = AppState.shared
        let subscriptions = SubscriptionsModel.shared
        let accounts = state.profilesList.map { profile in
            LocalAPIState.AccountInput(
                profile: profile,
                usage: state.usageByAccount[profile.id],
                isActive: profile.id == state.activeProfileID,
                isStale: state.isUsageStale(for: profile.id),
                suggestsReconnect: state.suggestsReconnect(for: profile.id),
                hasEnded: subscriptions.hasEnded(profile)
            )
        }
        return LocalAPIState.make(
            accounts: accounts,
            automatic: LocalAPIState.Automatic(
                enabled: state.autoSwitchEnabled,
                byPace: state.switchByPace,
                paused: state.autoSwitchEnabled && state.autoSwitchPausedByManualLogin,
                next: state.nextAutoSwitchTarget
            ),
            undoTarget: state.undoTargetID,
            forecast: state.coverageForecast,
            pace: state.paceSummary.currentPace,
            codex: CodexModel.shared.visibleLimits,
            now: Date()
        )
    }

    /// Lee el estado dentro de `withObservationTracking`: cualquier cambio de
    /// lo leído vuelve a llamar aquí, y solo se avisa si el resultado cambia.
    private func publishChanges() {
        let (state, scanAt) = withObservationTracking {
            (Self.currentState(), TokenUsageModel.shared.lastScanAt)
        } onChange: {
            // Llega antes de que el valor cambie: se lee en la vuelta siguiente.
            Task { @MainActor in LocalAPIController.shared.publishChanges() }
        }
        guard let server else { return }
        if state != lastState {
            lastState = state
            server.broadcast(.state(state))
        }
        if scanAt != lastScanAt {
            lastScanAt = scanAt
            server.broadcast(.usage(scannedAt: scanAt))
        }
    }
}

/// Las peticiones se atienden en el actor principal, como las del panel.
private struct LocalAPIHandler: LocalAPIHandling {
    let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    func state() async -> LocalAPIState {
        await LocalAPIController.currentState()
    }

    func usage(range: LocalAPIUsageRange, account: String?) async -> LocalAPIUsage {
        let ledger = await TokenUsageModel.shared.ledger
        return LocalAPIUsage.make(ledger: ledger, range: range, account: account, now: Date())
    }

    func history(account: String) async -> LocalAPIHistory? {
        let known = await AppState.shared.profilesList.contains { $0.id == account }
        guard known else { return nil }
        let samples = await Task.detached(priority: .utility) {
            UsageHistoryStore().load().samples(for: account)
        }.value
        return LocalAPIHistory.make(account: account, samples: samples)
    }

    func switchAccount(to profileID: String) async -> Result<String, LocalAPIErrorCode> {
        let started: Result<Task<Result<AccountIdentity, Error>, Never>?, LocalAPIErrorCode> = await MainActor.run {
            let state = AppState.shared
            let action = LocalAPIAction.forSwitch(
                to: state.profilesList.first { $0.id == profileID },
                activeID: state.activeProfileID, isSwitching: state.isSwitchingAccount
            )
            switch action {
            case .refuse(let code): return .failure(code)
            case .nothingToDo: return .success(nil)
            case .start: return state.switchTo(profileID).map { .success($0) } ?? .failure(.busy)
            }
        }
        switch started {
        case .failure(let code):
            return .failure(code)
        case .success(nil):
            return .success(profileID)
        case .success(let task?):
            return Self.outcome(await task.value)
        }
    }

    func undo() async -> Result<String, LocalAPIErrorCode> {
        let started: Result<Task<Result<AccountIdentity, Error>, Never>, LocalAPIErrorCode> = await MainActor.run {
            let state = AppState.shared
            let action = LocalAPIAction.forUndo(canUndo: state.canUndo, isSwitching: state.isSwitchingAccount)
            if case .refuse(let code) = action { return .failure(code) }
            return state.undo().map { .success($0) } ?? .failure(.busy)
        }
        switch started {
        case .failure(let code): return .failure(code)
        case .success(let task): return Self.outcome(await task.value)
        }
    }

    func setAutomatic(_ enabled: Bool) async -> Bool {
        await MainActor.run {
            AppState.shared.autoSwitchEnabled = enabled
            return AppState.shared.autoSwitchEnabled
        }
    }

    /// Con la escritura del panel, que guarda con su candado y relee: lo que
    /// se contesta es lo que queda en el archivo.
    func setSharedCaps(_ caps: LocalAPICaps, account: String) async -> Result<LocalAPICaps, LocalAPIErrorCode> {
        let known = await MainActor.run { AppState.shared.profilesList.contains { $0.id == account } }
        guard known else { return .failure(.notFound) }
        let percents = caps.percents
        let saved = await AppState.shared.applySharedCaps(fiveHour: percents.fiveHour, weekly: percents.weekly, for: account)
        guard saved else { return .failure(.failed) }
        return await MainActor.run { () -> Result<LocalAPICaps, LocalAPIErrorCode> in
            guard let profile = AppState.shared.profilesList.first(where: { $0.id == account }) else { return .failure(.notFound) }
            return .success(LocalAPICaps(profile: profile) ?? LocalAPICaps(fiveHour: nil, weekly: nil))
        }
    }

    private static func outcome(_ result: Result<AccountIdentity, Error>) -> Result<String, LocalAPIErrorCode> {
        switch result {
        case .success(let identity): .success(identity.id)
        case .failure(SwitchError.profileNeedsLogin): .failure(.needsLogin)
        case .failure(SwitchError.profileNotFound): .failure(.notFound)
        case .failure(SwitchError.nothingToUndo): .failure(.nothingToUndo)
        case .failure: .failure(.failed)
        }
    }
}
