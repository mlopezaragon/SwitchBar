import Foundation

/// Restablecimiento gratuito de los límites que Anthropic regala por tiempo
/// limitado, como el de las fiestas de 2026: uno por cuenta, que devuelve a
/// cero la ventana de 5 h y la semana sin mover la fecha de su reinicio.
///
/// El servidor solo se lo enseña a Claude Code y a claude.ai (ver
/// `LimitResets.ineligibleReason`), y SwitchBar no se hace pasar por ellos.
/// No le hace falta: las condiciones son públicas y el historial de uso dice
/// qué cuentas ya lo han gastado (`UsageHistory.weeklyResetUsed`).
public struct LimitResetOffer: Sendable, Equatable {
    public var id: String
    /// Desde cuándo se puede usar.
    public var startsAt: Date
    /// Solo lo tienen los planes empezados, y las plazas añadidas, antes.
    public var createdBefore: Date
    /// Desde entonces, el que no se haya usado se pierde.
    public var endsAt: Date

    public init(id: String, startsAt: Date, createdBefore: Date, endsAt: Date) {
        self.id = id
        self.startsAt = startsAt
        self.createdBefore = createdBefore
        self.endsAt = endsAt
    }

    /// Del 21 de diciembre de 2026 a las 11:00 al 24 a las 23:59, hora del
    /// Pacífico, para cuentas de pago anteriores al 21 a las 10:00.
    /// https://support.claude.com/en/articles/19096155-holiday-2026-usage-promotion
    public static let holiday2026 = LimitResetOffer(
        id: "holiday-2026",
        startsAt: ISO8601.parse("2026-12-21T19:00:00Z")!,
        createdBefore: ISO8601.parse("2026-12-21T18:00:00Z")!,
        endsAt: ISO8601.parse("2026-12-25T07:59:00Z")!
    )

    public static let all = [holiday2026]

    /// La oferta que se puede usar en este momento.
    public static func current(at now: Date) -> LimitResetOffer? {
        all.first { $0.startsAt <= now && now < $0.endsAt }
    }

    /// La cuenta tiene derecho a él, hasta donde se sabe. Sin fechas se
    /// supone que sí: casi todos los planes son anteriores. Cuándo se añadió
    /// una plaza a una Team no se ve. El usuario puede corregirlo en la
    /// ventana de detalle (`LimitResetStatus.excluded`).
    public func includes(_ profile: AccountProfile) -> Bool {
        guard profile.plan != nil else { return false }
        return profile.planSince.map { $0 < createdBefore } ?? true
    }

    /// El restablecimiento, pendiente de usar.
    public func pending(calendar: Calendar = .current) -> PendingLimitReset {
        PendingLimitReset(endsAt: endsAt, calendar: calendar)
    }
}

/// Restablecimiento de la semana que una cuenta tiene y aún no ha usado.
public struct PendingLimitReset: Sendable, Equatable {
    /// Cuándo está previsto usarlo: la última noche antes de que caduque.
    public var plannedAt: Date
    /// Cuándo caduca.
    public var endsAt: Date
    /// Desde cuándo se avisa de que toca esa noche: esa misma mañana, por si
    /// por la noche el Mac está cerrado.
    public var announcedAt: Date

    /// Hora de este Mac a la que se cuenta con usarlo.
    static let plannedHour = 23
    static let announcedHour = 10
    /// Lo que debe quedar como mínimo entre esa hora y la caducidad.
    static let plannedMargin: TimeInterval = 30 * 60

    public init(plannedAt: Date, endsAt: Date, announcedAt: Date? = nil) {
        self.plannedAt = plannedAt
        self.endsAt = endsAt
        self.announcedAt = announcedAt
            ?? plannedAt.addingTimeInterval(-Double(Self.plannedHour - Self.announcedHour) * 3_600)
    }

    public init(endsAt: Date, calendar: Calendar = .current) {
        let latest = endsAt.addingTimeInterval(-Self.plannedMargin)
        let today = calendar.startOfDay(for: latest)
        let evening = [0, -1].lazy.compactMap { offset -> Date? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return calendar.date(bySettingHour: Self.plannedHour, minute: 0, second: 0, of: day)
        }.first { $0 <= latest }
        let planned = evening ?? latest
        self.init(
            plannedAt: planned, endsAt: endsAt,
            announcedAt: calendar.date(bySettingHour: Self.announcedHour, minute: 0, second: 0, of: planned)
                .map { min($0, planned) }
        )
    }

    /// Hasta cuándo cunde gastar la semana de la cuenta antes de usarlo: el
    /// restablecimiento devuelve lo gastado, así que lo que siga sin gastar
    /// entonces se pierde. `nil` si ya ha caducado.
    public func deadline(now: Date) -> Date? {
        if plannedAt > now { return plannedAt }
        return endsAt > now ? endsAt : nil
    }

    /// Qué conviene hacer con él.
    public enum Advice: Sendable, Equatable {
        /// Gastar antes la semana: cuanto más se gaste, más devuelve.
        case spendFirst
        /// La semana está agotada, pero se reinicia sola tan pronto que cunde
        /// más esperar a esa fecha y guardarlo para lo que se gaste después.
        case waitForWeeklyReset(Date)
        /// Usarlo ya: la semana está agotada, o es la última noche.
        case useNow
    }

    /// Con la semana agotada, esperar solo compensa si se reinicia sola antes
    /// de la noche prevista y deja más tiempo para gastar la semana nueva del
    /// que se perdería sin la cuenta. Si no, usarlo cuanto antes devuelve lo
    /// mismo y deja más días para aprovecharlo.
    public func advice(for usage: UsageSnapshot, weeklyThreshold: Double, now: Date) -> Advice {
        guard let weekly = usage.sevenDay else { return .spendFirst }
        if now >= plannedAt {
            // Por un punto no compensa, y el historial no vería que se usó.
            return weekly.utilization >= UsageHistory.resetMinimumDrop ? .useNow : .spendFirst
        }
        guard weekly.utilization >= weeklyThreshold else { return .spendFirst }
        if let reset = weekly.resetsAt, reset > now, reset < plannedAt,
           reset.timeIntervalSince(now) < plannedAt.timeIntervalSince(reset) {
            return .waitForWeeklyReset(reset)
        }
        return .useNow
    }
}

/// Qué se sabe del restablecimiento gratuito de una cuenta.
public enum LimitResetStatus: Sendable, Equatable {
    /// No hay ninguno vigente para ella.
    case none
    /// Hay una oferta vigente, pero su plan parece posterior.
    case excluded
    case pending(PendingLimitReset)
    /// Ya usado, y cuándo si se sabe.
    case used(at: Date?)

    public var pending: PendingLimitReset? {
        if case .pending(let reset) = self { return reset }
        return nil
    }
}

/// Cuándo avisar de los restablecimientos por usar: de cada cuenta al
/// agotarse; el último día, por la mañana, de todas las que quedan; esa noche,
/// de las que conviene usar ya, y otra vez cuando están a punto de caducar.
public struct LimitResetReminder: Sendable {
    public struct Candidate: Sendable, Equatable {
        public var id: String
        public var pending: PendingLimitReset
        /// De cuándo es la última lectura de su uso.
        public var readAt: Date

        public init(id: String, pending: PendingLimitReset, readAt: Date) {
            self.id = id
            self.pending = pending
            self.readAt = readAt
        }
    }

    /// Una cuenta agotada que sigue igual no se repite antes.
    static let repeatInterval: TimeInterval = 12 * 3_600
    /// Lo que falta para que caduque cuando se avisa por última vez.
    static let lastCall: TimeInterval = 90 * 60
    /// Una lectura más vieja puede ser de antes de que el usuario lo usara.
    static let freshness: TimeInterval = 15 * 60
    /// Al abrir la app, o al despertar el Mac, las cuentas se releen de una
    /// en una: se espera este rato para dar un solo aviso.
    static let gathering: TimeInterval = 10 * 60

    private var gatheringSince: Date?
    private var lastDayGatheringSince: Date?

    public init() {}

    /// Cuentas de las que avisar que conviene usarlo ya, o ninguna.
    ///
    /// La última noche entran también las que no se han podido leer hace
    /// poco: vale más avisar de una que ya lo usó que callar una que lo pierde.
    /// - Parameters:
    ///   - candidates: las que conviene restablecer ya.
    ///   - notifiedAt: cuándo se avisó por última vez de cada una.
    public mutating func due(
        _ candidates: [Candidate], notifiedAt: [String: Date], now: Date
    ) -> [Candidate] {
        let isLastNight = candidates.contains { now >= $0.pending.plannedAt }
        let named = isLastNight ? candidates : candidates.filter { Self.isFresh($0, now: now) }
        let isNew = named.contains { candidate in
            let last = notifiedAt[candidate.id] ?? .distantPast
            let lastCall = candidate.pending.endsAt.addingTimeInterval(-Self.lastCall)
            if now >= lastCall { return last < lastCall }
            if now >= candidate.pending.plannedAt { return last < candidate.pending.plannedAt }
            return now.timeIntervalSince(last) >= Self.repeatInterval
        }
        guard isNew else {
            gatheringSince = nil
            return []
        }
        return Self.isGathered(candidates, since: &gatheringSince, now: now) ? named : []
    }

    /// Cuentas de las que avisar, una sola vez, de que toca usarlo esta noche.
    /// - Parameters:
    ///   - pending: las que lo tienen y aún no conviene restablecer.
    ///   - notifiedAt: cuándo se dio este aviso por última vez.
    public mutating func dueTonight(
        _ pending: [Candidate], notifiedAt: Date?, now: Date
    ) -> [Candidate] {
        let tonight = pending.filter { $0.pending.announcedAt <= now && now < $0.pending.plannedAt }
        guard tonight.contains(where: { (notifiedAt ?? .distantPast) < $0.pending.announcedAt }) else {
            lastDayGatheringSince = nil
            return []
        }
        return Self.isGathered(tonight, since: &lastDayGatheringSince, now: now) ? tonight : []
    }

    private static func isFresh(_ candidate: Candidate, now: Date) -> Bool {
        now.timeIntervalSince(candidate.readAt) <= freshness
    }

    /// Todas están recién leídas, o ya se ha esperado bastante por las que no.
    private static func isGathered(_ candidates: [Candidate], since: inout Date?, now: Date) -> Bool {
        let start = since ?? now
        let isUrgent = candidates.contains { $0.pending.endsAt.timeIntervalSince(now) <= 2 * gathering }
        guard isUrgent || now.timeIntervalSince(start) >= gathering
                || candidates.allSatisfy({ isFresh($0, now: now) }) else {
            since = start
            return false
        }
        since = nil
        return true
    }
}

/// Lo que el usuario ha dicho a mano sobre el restablecimiento de sus
/// cuentas. Manda sobre lo detectado hasta que se detecte otro uso después.
public struct LimitResetMarks: Sendable, Equatable {
    public var usedAt: [String: Date]
    public var pendingAt: [String: Date]

    public init(usedAt: [String: Date] = [:], pendingAt: [String: Date] = [:]) {
        self.usedAt = usedAt
        self.pendingAt = pendingAt
    }

    public mutating func mark(_ account: String, used: Bool, now: Date) {
        usedAt[account] = used ? now : nil
        pendingAt[account] = used ? nil : now
    }
}

extension LimitResetStatus {
    /// - Parameters:
    ///   - resets: lo que diga el servidor de la cuenta. Si algún día lo
    ///     enseña a SwitchBar, manda sobre todo lo demás.
    ///   - detectedAt: cuándo se vio usar uno en el historial de la cuenta.
    public static func of(
        _ profile: AccountProfile,
        resets: LimitResets?,
        detectedAt: Date?,
        marks: LimitResetMarks = LimitResetMarks(),
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LimitResetStatus {
        if let resets, resets.eligible {
            let weekly = resets.current(now: now).filter { $0.kind == .weekly || $0.kind == .full }
            let ends = weekly.filter { $0.resetsLeft > 0 && !$0.paused }.compactMap(\.endsAt).min()
            if let ends { return .pending(PendingLimitReset(endsAt: ends, calendar: calendar)) }
            return !weekly.isEmpty && weekly.allSatisfy { $0.resetsLeft == 0 } ? .used(at: nil) : .none
        }
        guard let offer = LimitResetOffer.current(at: now) else { return .none }
        // Lo anterior a la oferta habla de otro restablecimiento.
        func during(_ date: Date?) -> Date? { date.flatMap { $0 >= offer.startsAt ? $0 : nil } }
        let markedPending = during(marks.pendingAt[profile.id])
        if let detected = during(detectedAt), detected > (markedPending ?? .distantPast) {
            return .used(at: detected)
        }
        if during(marks.usedAt[profile.id]) != nil { return .used(at: nil) }
        // Marcarlo como pendiente también sirve para una cuenta que, por sus
        // fechas, parecía no tenerlo.
        guard markedPending != nil || offer.includes(profile) else {
            return profile.plan == nil ? .none : .excluded
        }
        return .pending(offer.pending(calendar: calendar))
    }
}

extension UsageHistory {
    /// La semana de la cuenta tiene que bajar al menos estos puntos…
    static let resetMinimumDrop: Double = 2
    /// …y quedarse como mucho en estos: entre dos lecturas de una cuenta
    /// agotada puede pasar una hora, y en ese rato ya se ha vuelto a gastar.
    static let resetMaximumLeft: Double = 30

    /// Última vez que la semana de la cuenta volvió casi a cero antes de su
    /// reinicio y conservando su fecha, desde `start`: es lo que hace un
    /// restablecimiento. El reinicio de cada semana, y un cambio de ciclo,
    /// cambian la fecha.
    public func weeklyResetUsed(by account: String, since start: Date) -> Date? {
        let samples = samples(for: account)
        return zip(samples, samples.dropFirst()).reversed().first { older, newer in
            newer.at >= start && Self.isWeeklyReset(from: older, to: newer)
        }?.1.at
    }

    static func isWeeklyReset(from older: UsageSample, to newer: UsageSample) -> Bool {
        guard let before = older.sevenDay, let after = newer.sevenDay,
              let reset = older.sevenDayResetsAt, newer.at < reset,
              newer.sevenDayResetsAt != nil,
              UsageSample.close(reset, newer.sevenDayResetsAt, tolerance: 3_600) else { return false }
        return before - after >= resetMinimumDrop
            && after <= resetMaximumLeft
            && after <= before / 2
    }
}
