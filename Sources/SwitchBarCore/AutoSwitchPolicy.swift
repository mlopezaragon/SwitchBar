import Foundation

/// Estado de uso de una cuenta para la política de cambio automático.
public struct AccountUsageState: Sendable {
    public var id: String
    public var usage: UsageSnapshot?
    public var needsLogin: Bool
    /// El usuario salió a mano de esta cuenta hace poco: aún no se ha
    /// reiniciado la ventana de 5 h que tenía abierta o, si no tenía ninguna,
    /// no han pasado cinco horas (ver `AutoSwitchPolicy.leftByUserUntil`).
    /// Puede saber algo que la app no ve: la cuenta va detrás de las demás
    /// que tienen margen útil (no de las que se dejarían enseguida) y el modo
    /// autónomo no vuelve a ella por su cuenta.
    public var leftByUser: Bool
    /// Cuenta compartida con un tope personal. Su uso ya llega reescalado al
    /// tope; además, nunca se deja activa para esperar a que se recupere,
    /// porque lo que gastara por encima del tope sería de la otra persona.
    public var hasPersonalCap: Bool
    /// Puntos de 5 h por hora que gastaría si se usara ahora, según el ritmo
    /// medido. `nil` si todavía no se sabe.
    public var fiveHourPace: Double?
    /// Cota alta del ritmo medido ahora mismo en esta cuenta. Solo la tiene
    /// la cuenta que se está usando; es la que decide un cambio por ritmo.
    public var fiveHourPaceUpper: Double?
    /// Puntos de la semana general que cuesta cada punto de 5 h (Max, Ultra).
    public var weeklyPerFiveHour: Double?
    /// Puntos de la semana general por hora que gastaría si se usara ahora,
    /// en una cuenta sin límite de 5 h (Ultra verificada), que no tiene
    /// ventana con la que medir. `nil` si todavía no se sabe.
    public var weeklyPace: Double?
    /// Los mismos ritmos medidos a lo largo de los días, sin escalar por lo
    /// que se trabaja ahora. Con ellos se decide si da tiempo a gastar un
    /// cupo antes de que caduque (`AutoSwitchPolicy.weeklyQuotaAtRisk`).
    public var usualFiveHourPace: Double?
    public var usualWeeklyPace: Double?
    /// El ritmo obligó a dejarla y su ventana de 5 h de entonces sigue
    /// abierta: lo que le queda es para sus sesiones abiertas.
    public var leftByPace: Bool
    /// Restablecimiento gratuito que la cuenta aún no ha usado: lo que quede
    /// sin gastar de su semana al usarlo se pierde, así que adelanta el plazo
    /// para gastarla (ver `AutoSwitchPolicy.weeklyExpiry`).
    public var pendingReset: PendingLimitReset?

    public init(
        id: String,
        usage: UsageSnapshot?,
        needsLogin: Bool,
        leftByUser: Bool = false,
        hasPersonalCap: Bool = false,
        fiveHourPace: Double? = nil,
        fiveHourPaceUpper: Double? = nil,
        weeklyPerFiveHour: Double? = nil,
        weeklyPace: Double? = nil,
        usualFiveHourPace: Double? = nil,
        usualWeeklyPace: Double? = nil,
        leftByPace: Bool = false,
        pendingReset: PendingLimitReset? = nil
    ) {
        self.id = id
        self.usage = usage
        self.needsLogin = needsLogin
        self.leftByUser = leftByUser
        self.hasPersonalCap = hasPersonalCap
        self.fiveHourPace = fiveHourPace
        self.fiveHourPaceUpper = fiveHourPaceUpper
        self.weeklyPerFiveHour = weeklyPerFiveHour
        self.weeklyPace = weeklyPace
        self.usualFiveHourPace = usualFiveHourPace
        self.usualWeeklyPace = usualWeeklyPace
        self.leftByPace = leftByPace
        self.pendingReset = pendingReset
    }
}

/// Motivo por el que una cuenta no puede recibir el cambio automático.
///
/// Distinguirlos importa: «no tiene margen» y «no se ha podido comprobar»
/// son situaciones muy distintas y merecen avisos distintos.
public enum CandidateRejection: Sendable, Equatable {
    /// Su sesión caducó: hace falta volver a iniciar sesión.
    case needsLogin
    /// Sin datos de uso vigentes; no se puede afirmar nada sobre su margen.
    case noUsageData
    /// Algún cupo relevante está en su umbral o por encima.
    case atLimit
}

/// Qué se perdería si una cuenta no se usara ahora. Ordena las candidatas
/// antes que cualquier fecha de reinicio.
///
/// Las cuentas que informan de su límite semanal (Max, Ultra y, desde el 2
/// de noviembre de 2026, también Team) se ordenan por lo que perdería su
/// semana, sea cual sea su plan: primero las que no darían tiempo a gastarla
/// antes de su reinicio y después las demás, y dentro de cada grupo la que
/// antes se reinicia. Así se gasta primero el cupo que antes caduca. Con un
/// restablecimiento gratuito pendiente, la semana caduca al usarlo
/// (`AutoSwitchPolicy.weeklyExpiry`).
///
/// Una cuenta sin límite semanal a la vista (las Team antes de esa fecha, o
/// si Anthropic vuelve a ocultarlo) solo gasta su ventana de 5 h, que vuelve
/// a llenarse sin gastar semana: va antes que todas las demás. Entre ellas,
/// una ventana sin abrir va antes que una abierta que aún da tiempo a gastar:
/// sus cinco horas no empiezan a contar hasta que se usa, y cada minuto que
/// espera retrasa su siguiente recarga.
public enum QuotaUrgency: Int, Sendable, Comparable {
    /// Cuenta sin límite semanal a la vista con su ventana de 5 h ya abierta
    /// y un margen que, al ritmo medido, no daría tiempo a gastar antes de su
    /// reinicio: si no se usa ya, se pierde.
    case expiring
    /// Cuenta sin límite semanal a la vista con su ventana de 5 h sin abrir:
    /// no empieza a contar hasta que se usa, así que se abre cuanto antes
    /// para que vuelva a llenarse cuanto antes. No gasta cupo semanal.
    case renewable
    /// Cuenta sin límite semanal a la vista con su ventana de 5 h abierta y
    /// tiempo de sobra para gastar su margen antes del reinicio: puede
    /// esperar, y entre ellas va antes la que antes se reinicia.
    case open
    /// Cuenta con límite semanal, de cualquier plan, cuya semana no daría
    /// tiempo a gastar antes de su reinicio: va antes que las que pueden
    /// esperar.
    case weekAtRisk
    /// Cuenta con límite semanal que no corre peligro de perderse: entre
    /// ellas va antes la que antes se reinicia.
    case reserve

    public static func < (lhs: QuotaUrgency, rhs: QuotaUrgency) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Política pura (sin efectos) del cambio automático.
///
/// Disparo: la ventana de 5 h o la semana general alcanzan su umbral. Fable
/// participa únicamente cuando `considersFable` está activado. Con
/// `switchesByPace`, también cuando al ritmo medido la ventana de 5 h se
/// agotaría antes de `paceRunway`.
/// Candidatas: cuentas con sesión válida, datos de uso, y las ventanas
/// relevantes por debajo de sus respectivos umbrales. Una cuenta en su umbral
/// nunca es destino, por mucho cupo que le vaya a caducar. Un cambio por
/// ritmo, con la activa aún bajo su umbral, solo va a una cuenta que no se
/// dejaría enseguida (`accepts`).
/// Elección, por este orden:
/// 0. Las que tienen margen útil (`minimumUsefulRoom`) en todas sus ventanas
///    y no se dejarían en cuanto empezaran a usarse (`minimumServiceTime`)
///    van antes que las que obligarían a cambiar otra vez enseguida, aunque
///    el usuario las haya dejado a mano. Una cuenta casi agotada no es una
///    alternativa: se dejaría en minutos y se acabaría igual en la dejada a
///    mano. El 12 de noviembre de 2026 rrhh, a 2 puntos de su umbral
///    semanal, iba antes que formacion, dejada a mano con 51 de margen.
/// 1. Entre ellas, las que el usuario no ha dejado a mano (`leftByUser`).
///    Entre las de último recurso no manda lo que caduca, sino la que más
///    tardaría en llegar a su umbral (`timeToThreshold`): su cupo son
///    migajas, y la que más dura retrasa el siguiente cambio. Ese mismo día,
///    sin formacion, iba rrhh (unos 9 min) antes que backend (unos 22).
/// 2. Lo que se perdería si no se usa (`QuotaUrgency`). Primero las cuentas
///    sin límite semanal a la vista, que solo gastan su ventana de 5 h: la
///    abierta cuyo margen se perdería, después la que está sin abrir, para
///    que empiece a contar, y después las abiertas que pueden esperar.
///    Después las de límite semanal, sea cual sea su plan: primero las que no
///    darían tiempo a gastar su semana antes del reinicio.
/// 3. Dentro de cada grupo, la que antes perdería cupo, aunque sea por
///    minutos: el reinicio de su semana (o el restablecimiento gratuito que
///    tenga pendiente, si toca usarlo antes) o, sin semana a la vista, el de
///    su ventana de 5 h abierta. Una ventana sin abrir no caduca.
/// 4. Las que seguirían activas al menos `comfortableRunway`. Va después del
///    reinicio: una Team con mucha carga dura minutos, pero si su semana
///    caduca antes que la de una Ultra, se gasta antes.
/// 5. La que más tiempo aguantaría sin cortarse al ritmo medido.
/// 6. Menor uso de 5 h.
/// 7. Mayor margen ponderado de los cupos semanales que estén habilitados.
///
/// Si ninguna tiene margen, `recoveryTarget` deja activa la que antes se
/// recupera, para que Claude Code siga cuanto antes.
public struct AutoSwitchPolicy: Sendable {
    public var triggerThreshold: Double
    public var weeklyThreshold: Double
    public var fableThreshold: Double
    public var considersFable: Bool
    /// Gestión autónoma: cambiar sin esperar a un límite a la cuenta que va
    /// antes en el orden de elección. Ver `expiringQuotaTarget`.
    public var anticipatesExpiringQuota: Bool
    /// Usar el ritmo medido: cambiar antes si la cuenta activa se va a
    /// agotar enseguida y no elegir destinos que se agotarían en minutos.
    public var switchesByPace: Bool

    /// Puntos hasta el umbral por debajo de los cuales una cuenta solo sirve
    /// de último recurso: se gastarían en minutos y habría que volver a cambiar.
    public static let minimumUsefulRoom: Double = 5
    /// Cuánto antes debe caducar el cupo de otra cuenta del mismo grupo para
    /// cambiar a ella sin esperar a un límite. Por debajo, el cambio no
    /// aprovecha nada.
    public static let anticipationMargin: TimeInterval = 30 * 60
    /// Margen mínimo, en todas sus ventanas informadas, de la cuenta a la que
    /// se adelanta el cambio. Con menos se gastaría enseguida y habría que
    /// volver a cambiar, solo para regresar en su siguiente ventana de 5 h.
    public static let anticipationMinimumRoom: Double = 15
    /// Si al ritmo medido la ventana de 5 h de la activa se agotaría antes de
    /// este plazo, se cambia ya: una sesión nueva no debe empezar en una
    /// cuenta a punto de cortarse, y el sondeo puede tardar en volver a mirar.
    public static let paceRunway: TimeInterval = 20 * 60
    /// El cambio por ritmo solo actúa a esta distancia del umbral, para que
    /// una ráfaga de trabajo no saque al usuario de una cuenta casi vacía.
    public static let paceTriggerMargin: Double = 30
    /// Tiempo que debe seguir activo un destino, al ritmo medido, para ir
    /// antes que las demás de su grupo con el mismo plazo. Con poco trabajo
    /// una ventana de Team entera dura poco más de una hora.
    public static let comfortableRunway: TimeInterval = 30 * 60
    /// Por debajo de este tiempo activa, un destino solo es último recurso:
    /// el umbral o el cambio por ritmo lo dejarían casi en cuanto se eligiera.
    public static let minimumServiceTime: TimeInterval = 5 * 60
    /// Tiempo activo que debe dar la cuenta a la que se adelanta un cambio.
    /// Con varias sesiones a la vez una Team nueva da unos diez minutos antes
    /// de que el cambio por ritmo la deje, y aun así conviene usarla antes
    /// que gastar la semana de una Max.
    public static let anticipationMinimumService: TimeInterval = 8 * 60
    /// Hasta dónde se mira la autonomía de una cuenta.
    public static let runwayHorizon: TimeInterval = 12 * 3_600
    /// Fracción del tiempo que se supone que se trabaja al estimar si una
    /// semana dará tiempo a gastarse. Quedarse corto solo adelanta su uso, y
    /// una semana gastada antes de su reinicio no pierde nada.
    public static let assumedWorkShare: Double = 0.5
    /// Sin saber cuánta semana cuesta cada punto de 5 h, se da por perdida la
    /// semana que se reinicia antes de este plazo.
    public static let unmeasuredWeeklyRisk: TimeInterval = 24 * 3_600
    /// Sin ritmo medido, se da por perdido el margen de una ventana de 5 h
    /// abierta que se reinicia antes de este plazo: una ventana entera de
    /// Team dura algo más de una hora de trabajo.
    public static let unmeasuredWindowRisk: TimeInterval = 60 * 60
    /// Puntos de 5 h por hora que se pueden gastar de media como mucho: una
    /// ventana entera cada cinco horas.
    static let sustainablePace: Double = 20
    /// Mientras está activa, la semana de una cuenta sigue contando como en
    /// peligro hasta que le sobre este tiempo.
    ///
    /// Sin este margen, usarla unos minutos bastaba para que dejara de correr
    /// peligro, la activa volvía a ser otra, y con esos minutos de espera
    /// volvía a correrlo: las dos se pasaban el turno cada diez minutos, y
    /// cada paso obliga a las sesiones a rehacer su contexto. Con ventana de
    /// 5 h es una ventana entera, para gastarla de una vez; sin ella basta una
    /// hora, que son dos de uso.
    func activeRiskSlack(_ account: AccountUsageState) -> TimeInterval {
        hasFiveHourLimit(account) ? 5 * 3_600 : 3_600
    }
    /// Cuánto antes que la activa debe recuperarse otra cuenta, cuando
    /// ninguna tiene margen, para dejarla activa a la espera.
    public static let recoveryMargin: TimeInterval = 15 * 60
    /// Lo que más dura la marca de una cuenta dejada a mano: una ventana de
    /// 5 h entera.
    public static let leftByUserHold: TimeInterval = 5 * 3_600
    /// Lo que se respeta una cuenta elegida a mano, si antes no llega a un
    /// límite, hasta que el modo autónomo vuelve a elegir por su cuenta: una
    /// ventana de 5 h. Sin plazo, con poco trabajo la elegida podía no llegar
    /// nunca a un límite, y otra cuenta perdía su semana mientras tanto.
    public static let manualChoiceHold: TimeInterval = 5 * 3_600

    /// Una cuenta elegida a mano en `madeAt` aún frena al modo autónomo. Una
    /// elección sin fecha, guardada por una versión anterior, ya no lo frena.
    public static func manualChoiceHolds(madeAt: Date?, now: Date = Date()) -> Bool {
        guard let madeAt else { return false }
        return now.timeIntervalSince(madeAt) < manualChoiceHold
    }

    public init(
        triggerThreshold: Double = 90,
        weeklyThreshold: Double = 95,
        fableThreshold: Double = 95,
        considersFable: Bool = false,
        anticipatesExpiringQuota: Bool = false,
        switchesByPace: Bool = false
    ) {
        self.triggerThreshold = triggerThreshold
        self.weeklyThreshold = weeklyThreshold
        self.fableThreshold = fableThreshold
        self.considersFable = considersFable
        self.anticipatesExpiringQuota = anticipatesExpiringQuota
        self.switchesByPace = switchesByPace
    }

    public func shouldSwitch(active: AccountUsageState) -> Bool {
        reachedThreshold(active) || paceRequiresSwitch(active)
    }

    /// Al ritmo medido, la ventana de 5 h de la activa se agotaría antes de
    /// `paceRunway`. Se calcula con la cota alta del ritmo: es mejor cambiar
    /// un poco antes que dejar que una sesión se corte.
    public func paceRequiresSwitch(_ active: AccountUsageState) -> Bool {
        guard let remaining = timeToFiveHourLimit(active) else { return false }
        return remaining <= Self.paceRunway
    }

    /// Tiempo hasta que la ventana de 5 h llegaría al 100 % al ritmo actual,
    /// o `nil` si no se mide o la cuenta aún está lejos del umbral.
    public func timeToFiveHourLimit(_ active: AccountUsageState) -> TimeInterval? {
        guard switchesByPace,
              let pace = active.fiveHourPaceUpper, pace > 0,
              active.usage != nil else { return nil }
        let used = fiveHourUtilization(active)
        guard used >= triggerThreshold - Self.paceTriggerMargin else { return nil }
        return max(0, 100 - used) / pace * 3_600
    }

    /// Algún cupo de la activa llegó a su umbral configurado.
    public func reachedThreshold(_ active: AccountUsageState) -> Bool {
        guard let usage = active.usage else { return false }
        if let fiveHour = usage.fiveHour,
           fiveHour.utilization >= triggerThreshold {
            return true
        }
        if let weekly = usage.sevenDay,
           weekly.utilization >= weeklyThreshold {
            return true
        }
        if considersFable,
           let fable = usage.sevenDayOpus,
           fable.utilization >= fableThreshold {
            return true
        }
        return false
    }

    /// Por qué se descarta esta cuenta, o `nil` si sirve como destino.
    ///
    /// Una instantánea vigente sin ventana de 5 h describe una cuenta sin
    /// sesión abierta (o cuya ventana ya se reinició): su consumo de 5 h es
    /// cero, no un dato desconocido, así que no la descalifica.
    public func rejection(for account: AccountUsageState) -> CandidateRejection? {
        if account.needsLogin { return .needsLogin }
        guard let usage = account.usage else { return .noUsageData }
        if fiveHourUtilization(account) >= triggerThreshold { return .atLimit }
        if let sevenDay = usage.sevenDay,
           sevenDay.utilization >= weeklyThreshold {
            return .atLimit
        }
        if considersFable,
           let opus = usage.sevenDayOpus,
           opus.utilization >= fableThreshold {
            return .atLimit
        }
        return nil
    }

    public func isCandidate(_ account: AccountUsageState) -> Bool {
        rejection(for: account) == nil
    }

    func fiveHourUtilization(_ account: AccountUsageState) -> Double {
        account.usage?.fiveHour?.utilization ?? 0
    }

    func weeklyMargin(_ account: AccountUsageState) -> Double {
        let sevenDay = account.usage?.sevenDay?.utilization ?? 0
        guard considersFable else {
            return 100 - sevenDay
        }
        let opus = account.usage?.sevenDayOpus?.utilization ?? 0
        return 0.6 * (100 - sevenDay) + 0.4 * (100 - opus)
    }

    /// Puntos que le quedan a la cuenta hasta el umbral más próximo de las
    /// ventanas que cuentan. Una semana no informada (Team) no se puede medir.
    func usefulRoom(_ account: AccountUsageState) -> Double {
        var room = triggerThreshold - fiveHourUtilization(account)
        if let sevenDay = account.usage?.sevenDay {
            room = min(room, weeklyThreshold - sevenDay.utilization)
        }
        if considersFable, let opus = account.usage?.sevenDayOpus {
            room = min(room, fableThreshold - opus.utilization)
        }
        return room
    }

    /// Cuándo caduca el cupo semanal de la cuenta.
    ///
    /// En las cuentas que informan de ambas, la semana general y la de Fable
    /// se reinician a la vez. Cuando falta la general (Team), la de Fable es
    /// la mejor estimación disponible. Sin ninguna, la semana aún no ha
    /// empezado y su cupo no caduca.
    public func weeklyDeadline(_ usage: UsageSnapshot) -> Date? {
        usage.sevenDay?.resetsAt ?? usage.sevenDayOpus?.resetsAt
    }

    /// Cuándo se pierde lo que quede sin gastar de la semana general: en su
    /// reinicio o, si toca antes, al usar el restablecimiento gratuito que la
    /// cuenta tenga pendiente, que devuelve lo gastado y nada más.
    ///
    /// Una cuenta que ya lo usó se queda con su reinicio. Es lo que las
    /// ordena entre sí: sin contar con él, una que se reinicia el 27 y ya ha
    /// gastado el suyo iría antes que otra que se reinicia el 28 y pierde su
    /// semana la noche del 24.
    public func weeklyExpiry(_ account: AccountUsageState, now: Date = Date()) -> Date? {
        let reset = account.usage?.sevenDay?.resetsAt
        guard account.usage?.sevenDay != nil,
              let planned = account.pendingReset?.deadline(now: now) else { return reset }
        return reset.map { min($0, planned) } ?? planned
    }

    /// La cuenta gasta un cupo semanal visible. Las Team lo informan desde el
    /// 2 de noviembre de 2026; antes solo informaban de Fable, su semana
    /// general no se veía y lo único que las limitaba a la vista era la
    /// ventana de 5 h. Si Anthropic vuelve a ocultarla, vuelven a ser así.
    public func hasWeeklyLimit(_ account: AccountUsageState) -> Bool {
        !(account.usage?.weeklyLimitUnreported ?? false)
    }

    /// La cuenta tiene ventana de 5 h. Una Ultra verificada no: solo la
    /// limitan sus semanas, y su ritmo se mide con `weeklyPace`.
    public func hasFiveHourLimit(_ account: AccountUsageState) -> Bool {
        !(account.usage?.fiveHourLimitRemoved ?? false)
    }

    /// Reinicio de la ventana de 5 h si ya está abierta y le queda margen
    /// útil: lo que no se gaste antes de esa hora se pierde.
    public func openWindowReset(_ account: AccountUsageState, now: Date = Date()) -> Date? {
        guard let window = account.usage?.fiveHour,
              let reset = window.resetsAt, reset > now,
              triggerThreshold - window.utilization >= Self.minimumUsefulRoom
        else { return nil }
        return reset
    }

    /// El margen de la ventana de 5 h abierta no daría tiempo a gastarse
    /// antes de su reinicio aunque se usara desde ahora la parte del tiempo
    /// que se suele trabajar (`assumedWorkShare`): o se usa ya, o se pierde.
    /// Sin ritmo medido, la que se reinicia antes de `unmeasuredWindowRisk`.
    public func openWindowAtRisk(_ account: AccountUsageState, now: Date = Date()) -> Bool {
        guard let reset = openWindowReset(account, now: now) else { return false }
        let remaining = reset.timeIntervalSince(now)
        guard let pace = account.usualFiveHourPace ?? account.fiveHourPace, pace > 0 else {
            return remaining <= Self.unmeasuredWindowRisk
        }
        let room = triggerThreshold - fiveHourUtilization(account)
        return remaining * Self.assumedWorkShare <= room / pace * 3_600
    }

    /// La semana de la cuenta se perdería con cupo sin gastar (`weeklyExpiry`)
    /// aunque se usara desde ahora todo lo que se suele trabajar.
    ///
    /// Su ventana de 5 h no deja gastar más de un cupo entero cada cinco
    /// horas, y cada punto de 5 h cuesta `weeklyPerFiveHour` de la semana.
    /// Sin ventana de 5 h (Ultra verificada) no hay ese freno y cuenta el
    /// ritmo semanal medido. Como no se trabaja sin parar, se cuenta con
    /// `assumedWorkShare` del tiempo que falta. Sin esa medida, se da por
    /// perdida la semana que se reinicia antes de `unmeasuredWeeklyRisk`.
    ///
    /// Los ritmos son los habituales, no los de la última media hora: esos
    /// dependen de qué cuenta esté activa (en una Ultra no se miden, y recién
    /// llegado a una Team salen bajos porque cuentan su rato en reposo). Con
    /// ellos, cada una veía en peligro a la otra y se pasaban el turno cada
    /// diez minutos.
    ///
    /// Con `whileActive`, además, `activeRiskSlack`.
    public func weeklyQuotaAtRisk(
        _ account: AccountUsageState, now: Date = Date(), whileActive: Bool = false
    ) -> Bool {
        guard let weekly = account.usage?.sevenDay,
              let reset = weeklyExpiry(account, now: now), reset > now else { return false }
        let room = weeklyThreshold - weekly.utilization
        guard room >= Self.minimumUsefulRoom else { return false }
        let remaining = reset.timeIntervalSince(now)
        let slack = whileActive ? activeRiskSlack(account) : 0
        guard hasFiveHourLimit(account) else {
            guard let pace = account.usualWeeklyPace ?? account.weeklyPace, pace > 0 else {
                return remaining <= Self.unmeasuredWeeklyRisk
            }
            return remaining * Self.assumedWorkShare <= room / pace * 3_600 + slack
        }
        guard let ratio = account.weeklyPerFiveHour, ratio > 0 else {
            return remaining <= Self.unmeasuredWeeklyRisk
        }
        let pace = min(
            account.usualFiveHourPace ?? account.fiveHourPace ?? Self.sustainablePace, Self.sustainablePace
        )
        guard pace > 0 else { return true }
        let needed = room / (pace * ratio) * 3_600
        return remaining * Self.assumedWorkShare <= needed + slack
    }

    /// Qué se perdería si la cuenta no se usara ahora.
    public func urgency(_ account: AccountUsageState, now: Date = Date()) -> QuotaUrgency {
        if hasWeeklyLimit(account) {
            return weeklyQuotaAtRisk(account, now: now) ? .weekAtRisk : .reserve
        }
        guard let reset = account.usage?.fiveHour?.resetsAt, reset > now else { return .renewable }
        return openWindowAtRisk(account, now: now) ? .expiring : .open
    }

    /// Cuánto tiempo seguido podría usarse la cuenta desde ahora sin que una
    /// sesión se corte, al ritmo medido, o `nil` si no hay ritmo.
    ///
    /// Una sesión sigue con su cuenta hasta agotarla, así que cuenta hasta el
    /// 100 %. Si la ventana de 5 h se reinicia antes, la sesión continúa con
    /// una ventana nueva: por eso una ventana a punto de reiniciarse aguanta
    /// mucho más de lo que sugiere su porcentaje.
    public func runway(_ account: AccountUsageState, now: Date = Date()) -> TimeInterval? {
        guard hasFiveHourLimit(account) else { return weeklyRunway(account, now: now) }
        guard switchesByPace,
              let pace = account.fiveHourPace, pace > 0,
              let usage = account.usage else { return nil }
        let toLimit = max(0, 100 - fiveHourUtilization(account)) / pace * 3_600
        var runway = toLimit
        if let reset = usage.fiveHour?.resetsAt, reset > now,
           reset.timeIntervalSince(now) < toLimit {
            let freshWindow = 100 / pace * 3_600
            runway = freshWindow >= 5 * 3_600
                ? Self.runwayHorizon
                : reset.timeIntervalSince(now) + freshWindow
        }
        if let weekly = usage.sevenDay, let ratio = account.weeklyPerFiveHour, ratio > 0 {
            let toWeeklyLimit = max(0, 100 - weekly.utilization) / (pace * ratio) * 3_600
            if weekly.resetsAt.map({ $0.timeIntervalSince(now) > toWeeklyLimit }) ?? true {
                runway = min(runway, toWeeklyLimit)
            }
        }
        return min(runway, Self.runwayHorizon)
    }

    /// Autonomía de una cuenta sin ventana de 5 h: hasta agotar su semana al
    /// ritmo semanal medido, salvo que antes se reinicie.
    func weeklyRunway(_ account: AccountUsageState, now: Date) -> TimeInterval? {
        guard switchesByPace,
              let pace = account.weeklyPace, pace > 0,
              let usage = account.usage else { return nil }
        guard let weekly = usage.sevenDay else { return Self.runwayHorizon }
        let toLimit = max(0, 100 - weekly.utilization) / pace * 3_600
        if let reset = weekly.resetsAt, reset > now, reset.timeIntervalSince(now) < toLimit {
            return Self.runwayHorizon
        }
        return min(toLimit, Self.runwayHorizon)
    }

    /// Cuánto tiempo seguiría activa la cuenta, al ritmo medido, antes de que
    /// el umbral o el cambio por ritmo la dejaran, o `nil` sin ritmo.
    ///
    /// Es lo que sirve de verdad como destino: a 340 puntos/h una Team nueva
    /// tarda 18 minutos en llegar al 100 %, pero el cambio por ritmo la deja
    /// al 60 %, a los 10. Si la ventana se reinicia antes, la cuenta sigue con
    /// una ventana nueva y vale su autonomía. Sin ventana de 5 h, la deja el
    /// umbral semanal.
    public func serviceTime(_ account: AccountUsageState, now: Date = Date()) -> TimeInterval? {
        guard let runway = runway(account, now: now) else { return nil }
        guard hasFiveHourLimit(account) else {
            guard let pace = account.weeklyPace, pace > 0,
                  let weekly = account.usage?.sevenDay else { return runway }
            let toLeave = max(0, weeklyThreshold - weekly.utilization) / pace * 3_600
            if let reset = weekly.resetsAt, reset > now, reset.timeIntervalSince(now) < toLeave {
                return runway
            }
            return min(toLeave, runway)
        }
        guard let pace = account.fiveHourPace, pace > 0 else { return nil }
        let paceLevel = 100 - pace * Self.paceRunway / 3_600
        let leaveAt = min(triggerThreshold, max(triggerThreshold - Self.paceTriggerMargin, paceLevel))
        let toLeave = max(0, leaveAt - fiveHourUtilization(account)) / pace * 3_600
        if let reset = account.usage?.fiveHour?.resetsAt, reset > now,
           reset.timeIntervalSince(now) < toLeave {
            return runway
        }
        return min(toLeave, runway)
    }

    /// Cuánto tiempo seguiría activa la cuenta, al ritmo medido, hasta que
    /// alguno de sus cupos llegara a su umbral, o `nil` sin ritmo. Un cupo
    /// que se reinicia antes no la deja. Fable no cuenta: no tiene ritmo.
    ///
    /// A diferencia de `serviceTime`, no cuenta el cambio por ritmo: ordena
    /// a las cuentas de último recurso, y desde una de ellas el cambio por
    /// ritmo no tiene adónde ir (solo va a una cuenta que `accepts`), así que
    /// sigue activa hasta su umbral.
    func timeToThreshold(_ account: AccountUsageState, now: Date) -> TimeInterval? {
        guard let usage = account.usage else { return nil }
        func until(_ room: Double, perHour pace: Double, resetsAt reset: Date?) -> TimeInterval {
            let time = max(0, room) / pace * 3_600
            if let reset, reset > now, reset.timeIntervalSince(now) < time { return Self.runwayHorizon }
            return min(time, Self.runwayHorizon)
        }
        var limits: [TimeInterval] = []
        if hasFiveHourLimit(account) {
            guard let pace = account.fiveHourPace, pace > 0 else { return nil }
            limits.append(until(
                triggerThreshold - fiveHourUtilization(account), perHour: pace,
                resetsAt: usage.fiveHour?.resetsAt
            ))
            if let weekly = usage.sevenDay, let ratio = account.weeklyPerFiveHour, ratio > 0 {
                limits.append(until(
                    weeklyThreshold - weekly.utilization, perHour: pace * ratio, resetsAt: weekly.resetsAt
                ))
            }
        } else {
            guard let pace = account.weeklyPace, pace > 0 else { return nil }
            if let weekly = usage.sevenDay {
                limits.append(until(weeklyThreshold - weekly.utilization, perHour: pace, resetsAt: weekly.resetsAt))
            }
        }
        return limits.min() ?? Self.runwayHorizon
    }

    /// Como destino no serviría: está casi en su umbral o, al ritmo medido,
    /// se dejaría casi en cuanto empezara a usarse.
    func wouldLeaveRightAway(_ account: AccountUsageState, service: TimeInterval?) -> Bool {
        usefulRoom(account) < Self.minimumUsefulRoom
            || (service.map { $0 < Self.minimumServiceTime } ?? false)
    }

    /// Primer momento en que la cuenta perdería cupo si no se usa: el
    /// reinicio de una ventana de 5 h ya abierta y con margen útil, o el de
    /// su semana general. Una ventana de 5 h sin abrir no caduca: empieza a
    /// contar cuando se usa. La semana de Fable no cuenta: sin semana general
    /// a la vista, lo que limita a la cuenta es su ventana de 5 h.
    public func expiryDeadline(_ account: AccountUsageState, now: Date = Date()) -> Date? {
        [openWindowReset(account, now: now), weeklyExpiry(account, now: now)]
            .compactMap { $0 }
            .min()
    }

    /// Plazo que ordena a las cuentas de una misma urgencia.
    ///
    /// Con límite semanal manda solo cuándo se pierde la semana, que es el
    /// cupo que caduca: lo que no se gaste en una ventana de 5 h se puede
    /// gastar en la siguiente mientras dure la semana. Contar también el
    /// reinicio de la ventana abierta dejaba mandar a la cuenta abierta en
    /// último lugar: el 4 de noviembre de 2026, trabajando a unos 15 puntos
    /// por hora, toda ventana abierta parecía perderse, y una Team con su
    /// semana a 38 h iba antes que otra que perdía la suya en 14.
    func deadline(_ account: AccountUsageState, urgency: QuotaUrgency, now: Date) -> Date? {
        switch urgency {
        case .expiring, .open: expiryDeadline(account, now: now)
        case .renewable: nil
        case .weekAtRisk, .reserve: weeklyExpiry(account, now: now)
        }
    }

    /// Clave de orden de una candidata, que se compara término a término:
    /// menor es mejor. Una cuenta sin nada que caduque va la última de su
    /// grupo: su cupo no se pierde por esperar.
    private func rank(_ account: AccountUsageState, now: Date) -> [Double] {
        let runway = runway(account, now: now)
        let service = serviceTime(account, now: now)
        let short = service.map { $0 < Self.comfortableRunway } ?? false
        let urgency = urgency(account, now: now)
        let deadline = deadline(account, urgency: urgency, now: now)?.timeIntervalSince1970 ?? .infinity
        let lastResort = wouldLeaveRightAway(account, service: service)
        return [
            Double((lastResort ? 2 : 0) + (account.leftByUser ? 1 : 0)),
            lastResort ? -(timeToThreshold(account, now: now) ?? 0) : 0,
            Double(urgency.rawValue),
            deadline,
            short ? 1 : 0,
            -(runway ?? 0),
            fiveHourUtilization(account),
            -weeklyMargin(account)
        ]
    }

    /// La mejor cuenta a la que cambiar, o nil si ninguna candidata sirve.
    public func bestCandidate(
        active: AccountUsageState,
        others: [AccountUsageState],
        now: Date = Date()
    ) -> String? {
        let candidates = others
            .filter { $0.id != active.id && isCandidate($0) }
            .map { (id: $0.id, rank: rank($0, now: now)) }
        return candidates.min { $0.rank.lexicographicallyPrecedes($1.rank) }?.id
    }

    /// La cuenta sirve de destino para dejar la activa.
    ///
    /// Con la activa en su umbral vale cualquier candidata, aunque solo sea
    /// último recurso. Si solo la mueve el ritmo, aún le queda margen, y sus
    /// sesiones abiertas la siguen gastando igual: cambiar a una cuenta que
    /// también se dejaría enseguida no gana nada y, al llegar a ella, el
    /// ritmo devolvería el cambio. Las dos se pasarían el turno sin parar.
    public func accepts(
        _ target: AccountUsageState,
        from active: AccountUsageState,
        now: Date = Date()
    ) -> Bool {
        guard target.id != active.id, isCandidate(target) else { return false }
        return reachedThreshold(active)
            || !wouldLeaveRightAway(target, service: serviceTime(target, now: now))
    }

    /// A qué cuenta cambiar cuando la activa tiene que dejarse, o nil si
    /// ninguna la acepta (`accepts`).
    public func switchTarget(
        active: AccountUsageState,
        others: [AccountUsageState],
        now: Date = Date()
    ) -> String? {
        bestCandidate(
            active: active,
            others: others.filter { accepts($0, from: active, now: now) },
            now: now
        )
    }

    /// Decisión completa: a qué cuenta cambiar dada la situación actual, o nil.
    public func decision(
        active: AccountUsageState,
        all: [AccountUsageState],
        now: Date = Date()
    ) -> String? {
        guard shouldSwitch(active: active) else { return nil }
        return switchTarget(active: active, others: all, now: now)
    }

    /// Cuenta a la que conviene cambiar aunque la activa no esté en ningún
    /// límite, o nil.
    ///
    /// Mantiene activa la cuenta que va antes en el orden de elección: una
    /// de un grupo más urgente (`QuotaUrgency`), o del mismo grupo cuyo cupo
    /// caduca al menos `anticipationMargin` antes. Así se gasta siempre
    /// primero la semana que antes caduca: en cuanto la cuenta cuya semana
    /// antes se reinicia recupera margen en su ventana de 5 h, la activa le
    /// cede el sitio. Sin semana a la vista, una ventana sin abrir se abre
    /// aunque otra abierta tenga margen, nadie deja caducar el margen de una
    /// ventana abierta, y entre dos ventanas abiertas que dan tiempo a
    /// gastarse no se cambia: no aprovecha nada.
    /// El destino necesita un margen holgado (`anticipationMinimumRoom`) y,
    /// con ritmo medido, seguir activo al menos `anticipationMinimumService`:
    /// un cambio para unos minutos no compensa. Los umbrales se respetan
    /// igual que en cualquier cambio.
    ///
    /// Una cuenta que se dejó por ritmo (`leftByPace`) no recupera el turno
    /// hasta que se reinicie su ventana de 5 h: volver a ella duraba minutos,
    /// porque el mismo ritmo la dejaba otra vez.
    ///
    /// Una cuenta sin ventana de 5 h (Ultra verificada) se gasta tan deprisa
    /// como se trabaje: que su semana corra peligro no basta para dejar una
    /// activa cuyo cupo no caduca más tarde, porque gastar antes una u otra
    /// pierde lo mismo. Sin esta regla, varias Ultra con el mismo plazo (la
    /// noche del restablecimiento gratuito) se pasarían el turno sin parar:
    /// la que se usa deja de correr peligro y la que espera empieza a
    /// correrlo.
    public func expiringQuotaTarget(
        active: AccountUsageState,
        all: [AccountUsageState],
        now: Date = Date()
    ) -> String? {
        guard anticipatesExpiringQuota,
              active.usage != nil,
              !shouldSwitch(active: active) else { return nil }
        var activeUrgency = urgency(active, now: now)
        if activeUrgency == .reserve, weeklyQuotaAtRisk(active, now: now, whileActive: true) {
            activeUrgency = .weekAtRisk
        }
        let activeDeadline = deadline(active, urgency: activeUrgency, now: now)
        let ahead = all.filter { account in
            guard account.id != active.id,
                  !account.leftByUser, !account.leftByPace,
                  isCandidate(account),
                  usefulRoom(account) >= Self.anticipationMinimumRoom,
                  serviceTime(account, now: now).map({ $0 >= Self.anticipationMinimumService }) ?? true
            else { return false }
            let urgency = urgency(account, now: now)
            let paced = hasFiveHourLimit(account) || urgency != .weekAtRisk || activeUrgency != .reserve
            if urgency != activeUrgency, paced { return urgency < activeUrgency }
            guard urgency != .open,
                  let deadline = deadline(account, urgency: urgency, now: now),
                  deadline > now else { return false }
            guard let activeDeadline else { return true }
            return deadline.addingTimeInterval(Self.anticipationMargin) <= activeDeadline
        }
        return bestCandidate(active: active, others: ahead, now: now)
    }

    /// Hasta cuándo queda para el final una cuenta que el usuario acaba de
    /// dejar a mano: hasta que se reinicie la ventana de 5 h que tenía
    /// abierta o, si no tenía ninguna (o no tiene límite de 5 h), durante
    /// `leftByUserHold`; nunca más allá del reinicio de su semana.
    ///
    /// Hasta la 1.5.2 duraba hasta el reinicio semanal. Desde que las Team
    /// informan de su semana, eso apartaba durante días casi todas las
    /// cuentas, incluida la que antes iba a perder su semana, y dejaba sin
    /// efecto el orden por reinicio semanal. Una ventana basta para respetar
    /// lo que el usuario sepa y la app no vea.
    public func leftByUserUntil(leaving usage: UsageSnapshot?, now: Date = Date()) -> Date {
        var until = now.addingTimeInterval(Self.leftByUserHold)
        if let reset = usage?.fiveHour?.resetsAt, reset > now {
            until = min(until, reset)
        }
        if let weekly = usage.flatMap(weeklyDeadline), weekly > now {
            until = min(until, weekly)
        }
        return until
    }

    /// Cuándo recupera margen la activa: el reinicio más tardío de los cupos
    /// que la obligan a cambiar. Sin hora conocida, no se sabe y se supone
    /// lejano.
    func recovery(ofActive active: AccountUsageState, now: Date) -> Date {
        guard let usage = active.usage else { return .distantFuture }
        var blocking: [Date?] = []
        if fiveHourUtilization(active) >= triggerThreshold || paceRequiresSwitch(active) {
            blocking.append(usage.fiveHour?.resetsAt)
        }
        if let weekly = usage.sevenDay, weekly.utilization >= weeklyThreshold {
            blocking.append(weekly.resetsAt)
        }
        if considersFable, let fable = usage.sevenDayOpus, fable.utilization >= fableThreshold {
            blocking.append(fable.resetsAt)
        }
        return blocking.map { $0 ?? .distantFuture }.max() ?? now
    }

    /// Hora a la que recupera margen una cuenta que solo tiene bloqueada su
    /// ventana de 5 h, o `nil` si la bloquea otro cupo o no se sabe.
    func fiveHourRecovery(_ account: AccountUsageState, now: Date) -> Date? {
        guard let usage = account.usage else { return nil }
        if let weekly = usage.sevenDay, weekly.utilization >= weeklyThreshold { return nil }
        if considersFable, let fable = usage.sevenDayOpus, fable.utilization >= fableThreshold {
            return nil
        }
        guard let reset = usage.fiveHour?.resetsAt, reset > now else { return nil }
        return reset
    }

    /// Cuenta que dejar activa cuando la activa llegó a su umbral y ninguna
    /// otra tiene margen, o nil.
    ///
    /// Claude Code, al agotar su cuenta, sigue con la que esté activa y
    /// espera a que se recupere. Si ninguna tiene margen, conviene que esa
    /// sea la primera en recuperarse: la de la ventana de 5 h que antes se
    /// reinicia. Solo cuentan las que bloquea su ventana de 5 h y no tienen
    /// tope personal: esperar en ellas no gasta semana ni el cupo de otra
    /// persona. Debe recuperarse al menos `recoveryMargin` antes que la
    /// activa; si no, no compensa cambiar.
    ///
    /// Por ritmo no se espera: a la activa aún le queda margen, y desde una
    /// cuenta agotada el cambio ordinario volvería enseguida a ella.
    public func recoveryTarget(
        active: AccountUsageState,
        all: [AccountUsageState],
        now: Date = Date()
    ) -> String? {
        guard reachedThreshold(active),
              bestCandidate(active: active, others: all, now: now) == nil else { return nil }
        let activeRecovery = recovery(ofActive: active, now: now)
        let waiting = all.compactMap { account -> (id: String, at: Date)? in
            guard account.id != active.id,
                  !account.needsLogin,
                  !account.leftByUser,
                  !account.hasPersonalCap,
                  let at = fiveHourRecovery(account, now: now) else { return nil }
            return (account.id, at)
        }
        guard let first = waiting.min(by: { $0.at < $1.at }),
              first.at.addingTimeInterval(Self.recoveryMargin) <= activeRecovery
        else { return nil }
        return first.id
    }
}
