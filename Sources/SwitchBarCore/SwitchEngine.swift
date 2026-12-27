import Foundation

public enum SwitchError: Error, Equatable {
    case profileNotFound(String)
    case profileNeedsLogin(String)
    case nothingToUndo
    case unexpectedActiveAccount(expected: String, actual: String)
    /// El Llavero y ~/.claude.json no describen la misma cuenta: no es seguro
    /// volcar ni capturar hasta que Claude Code (o un cambio) los realinee.
    case inconsistentActiveState
}

extension SwitchError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .profileNotFound(let account):
            L10n.tr("switch.error.profile_not_found", account)
        case .profileNeedsLogin:
            L10n.tr("switch.error.profile_needs_login")
        case .nothingToUndo:
            L10n.tr("switch.error.nothing_to_undo")
        case .unexpectedActiveAccount:
            L10n.tr("switch.error.unexpected_active_account")
        case .inconsistentActiveState:
            L10n.tr("switch.error.inconsistent_active_state")
        }
    }
}

/// Cambio de cuenta activa de Claude Code.
///
/// Antes de escribir el perfil destino, vuelca las credenciales activas al
/// perfil de origen (si existe): Claude Code puede haberlas renovado y el
/// refresh token viejo quedaría inservible si no se recogiera.
public final class SwitchEngine: @unchecked Sendable {
    private let store: ClaudeCodeStore
    private let profiles: ProfileStore
    private let defaults: UserDefaults
    /// Serializa cambios manuales, automáticos y capturas disparadas por
    /// `/login`. Dos operaciones simultáneas podrían guardar credenciales de
    /// una cuenta bajo la identidad de otra.
    private let operationLock = NSRecursiveLock()

    private static let lastSwitchKey = "lastSwitchFromTo"
    private static let keychainOwnerKey = "keychainOwnerProfileID"

    /// Dueña de cada refresh token según el servidor, por su huella. Solo en
    /// memoria: en cada arranque se vuelve a preguntar.
    private var confirmedOwners: [String: String] = [:]

    public init(store: ClaudeCodeStore, profiles: ProfileStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.profiles = profiles
        self.defaults = defaults
    }

    public func activeProfileID() -> String? {
        operationLock.lock(); defer { operationLock.unlock() }
        return try? store.readActiveIdentity()?.id
    }

    /// Lee identidad y credenciales activas comprobando que describen la
    /// misma cuenta. Detecta dos estados descasados: la identidad cambió
    /// entre lecturas, o las credenciales del Llavero pertenecen a otro
    /// perfil guardado (cambio a medias). En ambos casos lanza
    /// `inconsistentActiveState` en vez de emparejar mal.
    private func readActivePair(chosenByUser: Bool = false) throws -> (AccountIdentity, OAuthCredentials)? {
        guard let identity = try store.readActiveIdentity(),
              let creds = try store.readActiveCredentials() else { return nil }
        try checkPairConsistency(identity: identity, credentials: creds, chosenByUser: chosenByUser)
        return (identity, creds)
    }

    /// Comprueba que identidad y credenciales describen la misma cuenta. La
    /// pertenencia se decide con la huella del refresh token guardada en cada
    /// perfil, sin leer sus secretos del Llavero (cada lectura podría abrir un
    /// diálogo de autorización).
    ///
    /// Una huella que no es de ningún perfil no demuestra nada: puede ser un
    /// `/login`, o la renovación de la cuenta de siempre mientras otro
    /// programa anotaba la suya en `~/.claude.json`. Darla por buena guardó
    /// el 23 de diciembre de 2026 la sesión de una Team dentro de una Ultra,
    /// que enseñó durante cuatro días los límites y los reinicios de la otra.
    /// Ver `unknownCredentials(_:belongTo:chosenByUser:)`.
    private func checkPairConsistency(
        identity: AccountIdentity,
        credentials: OAuthCredentials,
        chosenByUser: Bool = false
    ) throws {
        guard let recheck = try store.readActiveIdentity(), recheck.id == identity.id else {
            throw SwitchError.inconsistentActiveState
        }
        let fingerprint = AccountProfile.fingerprint(of: credentials.refreshToken)
        let owners = try profiles.loadProfiles().filter { $0.refreshTokenFingerprint == fingerprint }
        let isConsistent = owners.isEmpty
            ? unknownCredentials(credentials, belongTo: identity.id, chosenByUser: chosenByUser)
            : owners.allSatisfy { $0.id == identity.id }
        guard isConsistent else { throw SwitchError.inconsistentActiveState }
        defaults.set(identity.id, forKey: Self.keychainOwnerKey)
    }

    /// Unas credenciales que no son de ningún perfil guardado, ¿son de
    /// `profileID`? De más a menos fiable: lo que ha dicho el servidor, la
    /// cuenta que Claude Code anotó junto al token y, sin nada de eso, que la
    /// cuenta siga siendo la última que se vio en el Llavero: entonces es su
    /// renovación. Lo último no se exige cuando el usuario pide guardar la
    /// sesión que tiene abierta.
    private func unknownCredentials(
        _ credentials: OAuthCredentials,
        belongTo profileID: String,
        chosenByUser: Bool
    ) -> Bool {
        if let confirmed = confirmedOwners[AccountProfile.fingerprint(of: credentials.refreshToken)] {
            return ProfileID.sameLogin(confirmed, profileID)
        }
        if let stated = credentials.statedOwnerID {
            return ProfileID.sameLogin(stated, profileID)
        }
        guard !chosenByUser, let last = defaults.string(forKey: Self.keychainOwnerKey) else { return true }
        return ProfileID.sameLogin(last, profileID)
    }

    // MARK: Dueña de una sesión según el servidor

    /// Credenciales del Llavero de Claude Code que no son de ningún perfil
    /// guardado y de las que aún no ha respondido el servidor. Solo si su
    /// token sirve todavía para preguntarle.
    public func activeCredentialsToConfirm() throws -> OAuthCredentials? {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let creds = try store.readActiveCredentials(), !creds.isAccessTokenExpired() else { return nil }
        let fingerprint = AccountProfile.fingerprint(of: creds.refreshToken)
        guard confirmedOwners[fingerprint] == nil,
              try !profiles.loadProfiles().contains(where: { $0.refreshTokenFingerprint == fingerprint })
        else { return nil }
        return creds
    }

    /// Anota de quién ha dicho el servidor que son unas credenciales.
    public func confirmOwner(_ profileID: String, of credentials: OAuthCredentials) {
        operationLock.lock(); defer { operationLock.unlock() }
        confirmedOwners[AccountProfile.fingerprint(of: credentials.refreshToken)] = profileID
    }

    /// El servidor ya ha confirmado que estas credenciales son de `profileID`.
    public func isOwnerConfirmed(_ profileID: String, of credentials: OAuthCredentials) -> Bool {
        operationLock.lock(); defer { operationLock.unlock() }
        return confirmedOwners[AccountProfile.fingerprint(of: credentials.refreshToken)]
            .map { ProfileID.sameLogin($0, profileID) } ?? false
    }

    /// Perfil guardado al que pertenecen las credenciales del Llavero cuando
    /// `~/.claude.json` nombra otra cuenta, o `nil` si coinciden o no se
    /// puede saber (un refresh token que no es de ningún perfil y del que el
    /// servidor no ha respondido).
    private func credentialsOwnerIfIdentityDiffers() throws -> AccountProfile? {
        guard let identity = try store.readActiveIdentity(),
              let creds = try store.readActiveCredentials() else { return nil }
        let fingerprint = AccountProfile.fingerprint(of: creds.refreshToken)
        let saved = try profiles.loadProfiles()
        var owners = saved.filter { $0.refreshTokenFingerprint == fingerprint }
        if owners.isEmpty, let confirmed = confirmedOwners[fingerprint] {
            owners = saved.filter { $0.id == confirmed }
        }
        guard owners.count == 1, let owner = owners.first, owner.id != identity.id else { return nil }
        return owner
    }

    /// Devuelve a `~/.claude.json` la cuenta cuyas credenciales están en el
    /// Llavero cuando otro programa ha anotado allí la suya sin tocarlas.
    /// Devuelve la identidad restaurada, o `nil` si no había nada que corregir.
    ///
    /// Claude para escritorio arranca su propio Claude Code con el token de
    /// su cuenta en una variable de entorno. Ese proceso escribe su cuenta en
    /// `~/.claude.json`, que comparte con las terminales, pero no toca el
    /// Llavero: las terminales siguen gastando la cuenta del Llavero. El 4 de
    /// diciembre de 2026 eso hizo pasar por activa, dos veces, una Ultra
    /// compartida por encima de su tope personal, y SwitchBar lo tomó por un
    /// `/login` del usuario. Un `/login` de verdad escribe las dos cosas, con
    /// un refresh token nuevo de esa misma cuenta: ese caso no se toca.
    @discardableResult
    public func restoreIdentityOfActiveCredentials() throws -> AccountIdentity? {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let owner = try credentialsOwnerIfIdentityDiffers() else { return nil }
        let identity = try owner.identity()
        try store.writeActiveIdentity(identity)
        return identity
    }

    /// Vuelca el estado activo (credenciales + identidad) a su perfil, si existe.
    public func syncActiveIntoProfile() throws {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let (identity, creds) = try readActivePair() else { return }
        let known = try profiles.loadProfiles().contains {
            $0.id == identity.id
        }
        guard known else { return }
        try profiles.saveProfile(identity: identity, credentials: creds, onlyIfFresher: true)
    }

    /// Deja en la sesión oficial de Claude Code un token que SwitchBar acaba
    /// de renovar para la cuenta activa.
    ///
    /// Solo se usa cuando no hay ninguna sesión de Claude Code viva: es
    /// exactamente lo que Claude Code habría hecho al arrancar, y sin ello el
    /// refresh token que quedaría en su Llavero sería el viejo, ya rotado por
    /// el servidor, y la siguiente terminal pediría iniciar sesión.
    ///
    /// Comprueba bajo el mismo cerrojo que la cuenta activa sigue siendo la
    /// esperada: un cambio de cuenta simultáneo haría que se escribieran las
    /// credenciales de una cuenta bajo la identidad de otra.
    public func adoptRenewedActiveCredentials(
        _ credentials: OAuthCredentials,
        for profileID: String
    ) throws {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let identity = try store.readActiveIdentity(),
              identity.id == profileID else {
            throw SwitchError.inconsistentActiveState
        }
        try store.writeActiveCredentials(credentials)
    }

    @discardableResult
    public func switchTo(_ profileID: String) throws -> AccountIdentity {
        operationLock.lock(); defer { operationLock.unlock() }
        if let current = try store.readActiveIdentity(), current.id == profileID {
            try syncActiveIntoProfile()
            return current
        }
        let all = try profiles.loadProfiles()
        guard let target = all.first(where: { $0.id == profileID }) else {
            throw SwitchError.profileNotFound(profileID)
        }
        if target.needsLogin { throw SwitchError.profileNeedsLogin(profileID) }
        guard let creds = try profiles.credentials(for: profileID) else {
            throw SwitchError.profileNeedsLogin(profileID)
        }
        if creds.isRefreshTokenExpired() {
            try profiles.markNeedsLogin(profileID, true)
            throw SwitchError.profileNeedsLogin(profileID)
        }

        let previous = activeProfileID()
        // Una sola lectura del Llavero de Claude Code para todo el cambio:
        // sirve a la vez para volcar la sesión saliente a su perfil, para
        // preservar las demás claves (mcpOAuth…) y para poder revertir.
        let blob = try store.readCredentialsBlob()
        let previousCreds = blob?.credentials

        if let previousCreds,
           let previousIdentity = try store.readActiveIdentity(),
           all.contains(where: { $0.id == previousIdentity.id }) {
            try checkPairConsistency(identity: previousIdentity, credentials: previousCreds)
            try profiles.saveProfile(identity: previousIdentity, credentials: previousCreds, onlyIfFresher: true)
        }

        let identity = try target.identity()
        let base = try blob ?? ClaudeCodeStore.CredentialsBlob(dictionary: [:])
        let newBlob = try base.replacingCredentials(creds)
        try store.writeCredentialsBlob(newBlob)
        do {
            try store.writeActiveIdentity(
                identity,
                approvingAccountMoves: Self.accountMoves(among: all)
            )
        } catch {
            // Revertir el Llavero para no dejar credenciales e identidad descasadas.
            if let blob { try? store.writeCredentialsBlob(blob) }
            throw error
        }

        defaults.set(profileID, forKey: Self.keychainOwnerKey)
        if let previous, previous != profileID {
            defaults.set([previous, profileID], forKey: Self.lastSwitchKey)
        }
        return identity
    }

    /// Recuperación explícita tras una entrada activa corrupta o descasada.
    ///
    /// No intenta guardar la sesión saliente porque no se puede demostrar a
    /// qué cuenta pertenece. Si el blob aún es legible conserva sus claves
    /// auxiliares (mcpOAuth); si está truncado, reconstruye únicamente
    /// `claudeAiOauth` desde el perfil destino.
    @discardableResult
    public func repairAndSwitchTo(
        _ profileID: String
    ) throws -> AccountIdentity {
        operationLock.lock(); defer { operationLock.unlock() }
        let all = try profiles.loadProfiles()
        guard let target = all.first(where: {
            $0.id == profileID
        }) else {
            throw SwitchError.profileNotFound(profileID)
        }
        if target.needsLogin {
            throw SwitchError.profileNeedsLogin(profileID)
        }
        guard let creds = try profiles.credentials(for: profileID) else {
            throw SwitchError.profileNeedsLogin(profileID)
        }
        if creds.isRefreshTokenExpired() {
            try profiles.markNeedsLogin(profileID, true)
            throw SwitchError.profileNeedsLogin(profileID)
        }

        let previous = activeProfileID()
        let readableBlob = try? store.readCredentialsBlob()
        let base = try readableBlob
            ?? ClaudeCodeStore.CredentialsBlob(dictionary: [:])
        let repairedBlob = try base.replacingCredentials(creds)
        try store.writeCredentialsBlob(repairedBlob)

        let identity = try target.identity()
        do {
            try store.writeActiveIdentity(
                identity,
                approvingAccountMoves: Self.accountMoves(among: all)
            )
        } catch {
            if let readableBlob {
                try? store.writeCredentialsBlob(readableBlob)
            }
            throw error
        }
        defaults.set(profileID, forKey: Self.keychainOwnerKey)
        if let previous, previous != profileID {
            defaults.set([previous, profileID], forKey: Self.lastSwitchKey)
        }
        return identity
    }

    /// Pasos entre cualquier par de perfiles guardados, en los dos sentidos,
    /// con el nombre que les da Claude Code (ver
    /// `ClaudeCodeStore.approvedAccountMovesKey`). Un perfil sin organización
    /// (anterior a la 1.0.4 y sin ella en su identidad) no se puede nombrar y
    /// queda fuera.
    public static func accountMoves(among profiles: [AccountProfile]) -> Set<String> {
        let logins = Set(profiles.compactMap { profile -> String? in
            guard let organizationUuid = profile.organizationUuid,
                  !organizationUuid.isEmpty else { return nil }
            return ClaudeCodeStore.sessionLoginKey(
                accountUuid: profile.accountUuid,
                organizationUuid: organizationUuid
            )
        })
        return ClaudeCodeStore.accountMoves(among: logins)
    }

    /// Aprueba en Claude Code los pasos entre las cuentas guardadas que aún
    /// no lo estén, para que un cambio de cuenta no pare las sesiones
    /// abiertas. Se llama al arrancar y tras cada cambio del estado local,
    /// así una cuenta recién añadida queda cubierta antes de su primer cambio.
    /// Devuelve cuántos pasos añadió (0 si ya estaban todos).
    @discardableResult
    public func approveMovesBetweenSavedAccounts() throws -> Int {
        operationLock.lock(); defer { operationLock.unlock() }
        return try store.approveAccountMoves(
            Self.accountMoves(among: try profiles.loadProfiles())
        )
    }

    /// Alta de cuenta: guarda la sesión activa de Claude Code como perfil.
    @discardableResult
    public func captureActiveAsProfile(
        expectedProfileID: String? = nil
    ) throws -> AccountProfile {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let (identity, creds) = try readActivePair(chosenByUser: true) else {
            throw SwitchError.profileNotFound(L10n.tr("core.active_account"))
        }
        if let expectedProfileID,
           identity.id != expectedProfileID {
            throw SwitchError.unexpectedActiveAccount(
                expected: expectedProfileID,
                actual: identity.id
            )
        }
        return try profiles.saveProfile(identity: identity, credentials: creds)
    }

    public var canUndo: Bool {
        operationLock.lock(); defer { operationLock.unlock() }
        return (defaults.array(forKey: Self.lastSwitchKey) as? [String])?.count == 2
    }

    /// Perfil del que venía el último cambio: al que vuelve
    /// `undoLastSwitch()`. Puede ser una clave anterior a la 1.0.4, que
    /// `ProfileID.currentKey` traduce. Sin el cerrojo: solo lee una
    /// preferencia, y así no espera a que termine un cambio en curso.
    public var undoTargetKey: String? {
        guard let pair = defaults.array(forKey: Self.lastSwitchKey) as? [String], pair.count == 2 else { return nil }
        return pair[0]
    }

    @discardableResult
    public func undoLastSwitch() throws -> AccountIdentity {
        operationLock.lock(); defer { operationLock.unlock() }
        guard let pair = defaults.array(forKey: Self.lastSwitchKey) as? [String], pair.count == 2 else {
            throw SwitchError.nothingToUndo
        }
        // Un cambio hecho por la 1.0.3 o anterior guardó claves antiguas.
        let identity = try switchTo(
            ProfileID.currentKey(for: pair[0], profiles: try profiles.loadProfiles())
        )
        defaults.removeObject(forKey: Self.lastSwitchKey)
        return identity
    }
}
