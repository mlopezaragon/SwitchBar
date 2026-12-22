import Foundation

/// Lo que devuelve `state` y lo que lleva cada aviso `state`.
///
/// Los porcentajes van de 0 a 1 y las fechas en segundos desde 1970. Las
/// cuentas salen ordenadas por correo, como en el panel pero sin subir la
/// activa: así el orden no cambia al cambiar de cuenta. El correo no sale.
public struct LocalAPIState: Codable, Sendable, Equatable {
    public var accounts: [Account]
    public var automatic: Automatic
    /// Cuenta a la que vuelve `undo`, o `nil` si no hay nada que deshacer.
    public var undo: String?
    /// Hasta cuándo llega el cupo de todas las cuentas. Solo existe con el
    /// cambio automático y el ritmo activados, como en el panel.
    public var forecast: Forecast?
    /// Puntos de la ventana de 5 h por hora que gasta ahora la cuenta activa,
    /// cuando se está trabajando.
    public var pace: Double?
    /// `nil` si Codex no está instalado o el usuario lo ha ocultado.
    public var codex: Codex?

    public struct Account: Codable, Sendable, Equatable {
        /// `ProfileID`: cuenta y organización.
        public var id: String
        /// El nombre de la cuenta en Claude, si lo tiene y no es un correo.
        public var name: String?
        /// `pro`, `max`, `ultra`, `team` o `enterprise`.
        public var plan: String?
        /// Solo en Team y Enterprise, que pueden compartir correo con otra.
        public var organization: String?
        public var active: Bool
        public var needsLogin: Bool
        /// Anthropic no deja renovar su sesión: conviene volver a conectarla.
        public var reconnect: Bool
        /// La suscripción terminó y no se renovó.
        public var ended: Bool
        /// Sus datos son demasiado viejos para fiarse de ellos.
        public var stale: Bool
        public var fetchedAt: Double?
        /// Ultra: sin límite de 5 h.
        public var noFiveHourLimit: Bool
        /// Team: hay límite semanal, pero el servidor no dice cuánto queda.
        public var weekUnreported: Bool
        public var windows: [Window]
        /// Tu parte, si la cuenta se comparte: lo que el panel llama «mis topes».
        public var sharedCaps: LocalAPICaps? = nil
    }

    public struct Window: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable {
            case fiveHour, week
            /// La semana de Fable, aparte del resto de modelos.
            case weekFable
        }

        public var kind: Kind
        public var used: Double
        public var resetsAt: Double?
    }

    public struct Automatic: Codable, Sendable, Equatable {
        public var enabled: Bool
        public var byPace: Bool
        /// En pausa tras un `/login` reciente hecho a mano.
        public var paused: Bool
        /// Cuenta a la que iría si la activa llegara ahora a su límite.
        public var next: String?

        public init(enabled: Bool, byPace: Bool, paused: Bool, next: String?) {
            self.enabled = enabled
            self.byPace = byPace
            self.paused = paused
            self.next = next
        }
    }

    public struct Forecast: Codable, Sendable, Equatable {
        public enum Basis: String, Codable, Sendable {
            /// Ritmo medido ahora en la cuenta activa.
            case current
            /// Ritmo habitual: ahora no se está trabajando.
            case typical
        }

        /// A saltos de 5 minutos, como `resumesAt`. `nil`: el cupo llega más
        /// allá de `horizon`.
        public var runsOutAt: Double?
        public var resumesAt: Double?
        public var horizon: Double
        public var basis: Basis
    }

    public struct Codex: Codable, Sendable, Equatable {
        /// `plus`, `pro`, `prolite`… tal como lo anota Codex.
        public var plan: String?
        public var limitReached: Bool
        public var observedAt: Double
        public var windows: [CodexWindow]
    }

    public struct CodexWindow: Codable, Sendable, Equatable {
        /// Duración de la ventana: 300 la de 5 h, 10 080 la semanal.
        public var minutes: Int?
        public var used: Double
        public var resetsAt: Double?
    }
}

extension LocalAPIState {
    /// Una cuenta guardada con lo que el panel sabe de ella.
    public struct AccountInput: Sendable {
        public var profile: AccountProfile
        public var usage: UsageSnapshot?
        public var isActive: Bool
        public var isStale: Bool
        public var suggestsReconnect: Bool
        public var hasEnded: Bool

        public init(
            profile: AccountProfile, usage: UsageSnapshot?, isActive: Bool, isStale: Bool,
            suggestsReconnect: Bool, hasEnded: Bool
        ) {
            self.profile = profile
            self.usage = usage
            self.isActive = isActive
            self.isStale = isStale
            self.suggestsReconnect = suggestsReconnect
            self.hasEnded = hasEnded
        }
    }

    public static func make(
        accounts: [AccountInput], automatic: Automatic, undoTarget: String?, forecast: CoverageForecast?,
        pace: Double?, codex: CodexLimits?, now: Date
    ) -> LocalAPIState {
        let ordered = accounts.sorted {
            $0.profile.emailAddress.localizedCaseInsensitiveCompare($1.profile.emailAddress) == .orderedAscending
        }
        return LocalAPIState(
            accounts: ordered.map { account(from: $0, now: now) },
            automatic: automatic,
            undo: undoTarget,
            forecast: forecast.map {
                Forecast(
                    runsOutAt: stepped($0.runsOutAt),
                    resumesAt: stepped($0.resumesAt),
                    horizon: $0.horizon,
                    basis: $0.basis == .currentPace ? .current : .typical
                )
            },
            pace: pace,
            codex: codex.map { codexState(from: $0.current(at: now)) }
        )
    }

    /// La previsión se rehace en cada ronda, cada 5 s, y se mueve con ella
    /// aunque no pase nada: sin redondear, quien escucha recibiría el estado
    /// entero otra vez en cada una. Hacia abajo, para no prometer de más.
    private static func stepped(_ date: Date?) -> Double? {
        date.map { ($0.timeIntervalSince1970 / 300).rounded(.down) * 300 }
    }

    private static func account(from input: AccountInput, now: Date) -> Account {
        let profile = input.profile
        let plan = profile.plan
        return Account(
            id: profile.id,
            name: visibleName(profile.displayName),
            plan: plan?.rawValue,
            organization: plan?.isOrganization == true ? visibleName(profile.organizationName) : nil,
            active: input.isActive,
            needsLogin: profile.needsLogin,
            reconnect: input.suggestsReconnect,
            ended: input.hasEnded,
            stale: input.isStale,
            fetchedAt: input.usage?.fetchedAt.timeIntervalSince1970,
            noFiveHourLimit: input.usage?.fiveHourLimitRemoved ?? false,
            weekUnreported: input.usage?.weeklyLimitUnreported ?? false,
            windows: windows(of: input.usage, now: now),
            sharedCaps: LocalAPICaps(profile: profile)
        )
    }

    /// Algunas cuentas tienen el correo como nombre, y las organizaciones
    /// personales se llaman «…'s Organization» con el correo dentro: si hay
    /// una arroba, no sale.
    private static func visibleName(_ text: String?) -> String? {
        guard let name = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, !name.contains("@") else { return nil }
        return name
    }

    /// Las mismas ventanas que dibuja la tarjeta. Una ventana cuyo reinicio
    /// ya pasó está a cero hasta que se vuelva a usar, como al cargar la
    /// caché: su porcentaje ya no describe nada.
    private static func windows(of usage: UsageSnapshot?, now: Date) -> [Window] {
        guard let usage else { return [] }
        var result: [Window] = []
        func add(_ kind: Window.Kind, _ window: UsageWindow?) {
            guard let window else { return }
            let expired = window.resetsAt.map { $0 <= now } ?? false
            result.append(Window(
                kind: kind,
                used: expired ? 0 : min(max(window.utilization / 100, 0), 1),
                resetsAt: expired ? nil : window.resetsAt?.timeIntervalSince1970
            ))
        }
        if !usage.fiveHourLimitRemoved {
            // Sin ventana abierta el servidor no manda nada: es un 0 %.
            add(.fiveHour, usage.fiveHour ?? UsageWindow(utilization: 0, resetsAt: nil))
        }
        add(.week, usage.sevenDay)
        add(.weekFable, usage.sevenDayOpus)
        return result
    }

    private static func codexState(from limits: CodexLimits) -> Codex {
        Codex(
            plan: limits.planType,
            limitReached: limits.limitReached,
            observedAt: limits.observedAt.timeIntervalSince1970,
            windows: limits.windows.map {
                CodexWindow(
                    minutes: $0.windowMinutes,
                    used: min(max($0.usedPercent / 100, 0), 1),
                    resetsAt: $0.resetsAt?.timeIntervalSince1970
                )
            }
        )
    }
}

/// Lo que devuelve `usage`: tokens y coste equivalente en el API, por día y
/// por modelo, como la ventana de consumo.
public struct LocalAPIUsage: Codable, Sendable, Equatable {
    public var range: LocalAPIUsageRange
    /// Todos los días del periodo, del primero a hoy, también los que no
    /// tuvieron uso. `YYYY-MM-DD` en la zona horaria del Mac.
    public var days: [Day]
    /// De mayor a menor coste.
    public var models: [Model]
    public var tokens: Int64
    public var cost: Double
    /// Tokens de modelos sin precio conocido: no suman al coste.
    public var unpricedTokens: Int64
    /// Última lectura de las transcripciones.
    public var scannedAt: Double?

    public struct Day: Codable, Sendable, Equatable {
        public var day: String
        public var tokens: Int64
        public var cost: Double
        /// Lo de cada modelo ese día, de mayor a menor coste; vacío si no hubo uso.
        public var models: [Model]
    }

    public struct Model: Codable, Sendable, Equatable {
        /// Identificador canónico: `claude-opus-5-5`.
        public var id: String
        /// «Opus 5.5».
        public var name: String
        public var tokens: Int64
        public var cost: Double
    }

    /// - Parameter account: un `ProfileID`, `codex` para todo Codex, o `nil`
    ///   para todas las cuentas juntas.
    public static func make(
        ledger: TokenUsageLedger, range: LocalAPIUsageRange, account: String?, now: Date,
        timeZone: TimeZone = .current
    ) -> LocalAPIUsage {
        var selected = ledger
        if let account {
            selected.buckets = ledger.buckets.filter { entry in
                account == "codex" ? CodexUsage.isAccountKey(entry.key.account) : entry.key.account == account
            }
        }
        let today = LocalDay.number(of: now, timeZone: timeZone)
        // «Todo» empieza en el primer día con algo guardado de lo elegido, como el «Todo» de la ventana de consumo.
        let days = range.days(today: today, first: range == .all ? selected.firstDay : nil)
        let report = TokenUsageReport(ledger: selected, days: days, account: nil)
        let byDay = Dictionary(uniqueKeysWithValues: report.byDay.map { ($0.day, $0) })
        return LocalAPIUsage(
            range: range,
            days: days.map { day in
                let found = byDay[day]
                let totals = found?.totals ?? UsageTotals()
                return Day(
                    day: LocalDay.string(day), tokens: totals.counts.total, cost: totals.cost,
                    models: models(found?.byModel ?? [:])
                )
            },
            models: report.byModel.map {
                Model(
                    id: $0.id, name: ModelPricing.displayName($0.id),
                    tokens: $0.totals.counts.total, cost: $0.totals.cost
                )
            },
            tokens: report.total.counts.total,
            cost: report.total.cost,
            unpricedTokens: report.total.unpricedTokens,
            scannedAt: ledger.lastScanAt?.timeIntervalSince1970
        )
    }

    /// Los modelos de un día, de mayor a menor coste, como los del periodo.
    private static func models(_ totals: [String: UsageTotals]) -> [Model] {
        totals
            .sorted { ($0.value.cost, $0.value.counts.total, $1.key) > ($1.value.cost, $1.value.counts.total, $0.key) }
            .map { Model(id: $0.key, name: ModelPricing.displayName($0.key), tokens: $0.value.counts.total, cost: $0.value.cost) }
    }
}

/// Lo que devuelve `history`: las lecturas de una cuenta de la última semana.
public struct LocalAPIHistory: Codable, Sendable, Equatable {
    public var account: String
    public var samples: [Sample]

    public struct Sample: Codable, Sendable, Equatable {
        public var at: Double
        public var fiveHour: Double?
        public var fiveHourResetsAt: Double?
        public var week: Double?
        public var weekResetsAt: Double?
    }

    public static func make(account: String, samples: [UsageSample]) -> LocalAPIHistory {
        LocalAPIHistory(
            account: account,
            samples: samples.map {
                Sample(
                    at: $0.at.timeIntervalSince1970,
                    fiveHour: $0.fiveHour.map { min(max($0 / 100, 0), 1) },
                    fiveHourResetsAt: $0.fiveHourResetsAt?.timeIntervalSince1970,
                    week: $0.sevenDay.map { min(max($0 / 100, 0), 1) },
                    weekResetsAt: $0.sevenDayResetsAt?.timeIntervalSince1970
                )
            }
        )
    }
}
