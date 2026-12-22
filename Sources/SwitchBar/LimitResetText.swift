import Foundation
import SwitchBarCore

/// Textos de los restablecimientos de límite de una cuenta.
enum LimitResetText {
    /// "Restablecimientos: 1 de 2 · úsalo antes del 30 oct", o nil si la
    /// cuenta no tiene ninguno vigente.
    static func summary(_ resets: LimitResets?, now: Date = Date()) -> String? {
        guard let resets else { return nil }
        let total = resets.resetsTotal(now: now)
        guard total > 0 else { return nil }
        let left = resets.resetsLeft(now: now)
        guard let expiry = resets.nextExpiry(now: now) else {
            return L10n.tr("limit_resets.summary", left, total)
        }
        let until = format(expiry, template: "dMMM")
        return left == 1
            ? L10n.tr("limit_resets.summary_until.one", left, total, until)
            : L10n.tr("limit_resets.summary_until.many", left, total, until)
    }

    /// Una línea por lote: "5 horas: 1 de 2 · hasta el 30 oct, 18:00 · se
    /// usa al llegar a un límite". Sin lotes vigentes, una sola línea que lo
    /// dice y, si el servidor lo explica, por qué.
    static func rows(_ resets: LimitResets?, now: Date = Date()) -> [String] {
        guard let resets else { return [] }
        let current = resets.current(now: now)
        guard !current.isEmpty else {
            // Que no se vean desde SwitchBar no quiere decir que no haya.
            if hiddenFromThisApp(resets.ineligibleReason) {
                return [L10n.tr("limit_resets.reason.client")]
            }
            var parts = [L10n.tr("limit_resets.none")]
            if let reason = reason(resets.ineligibleReason) {
                parts.append(reason)
            }
            return [parts.joined(separator: " · ")]
        }
        return current.map { grant in
            var parts = [
                L10n.tr("limit_resets.row", kindName(grant), grant.resetsLeft, grant.resetsTotal)
            ]
            if let endsAt = grant.endsAt {
                parts.append(L10n.tr("limit_resets.until", format(endsAt, template: "dMMMjmm")))
            }
            if grant.resetsLeft > 0 {
                if grant.paused {
                    parts.append(L10n.tr("limit_resets.paused"))
                } else if grant.usableNow {
                    parts.append(L10n.tr("limit_resets.usable_now"))
                } else if grant.useRequiresLimit {
                    parts.append(L10n.tr("limit_resets.requires_limit"))
                }
            }
            return parts.joined(separator: " · ")
        }
    }

    /// Línea de la tarjeta para un restablecimiento gratuito pendiente, o
    /// `nil` si la cuenta no tiene ninguno.
    static func offerLine(_ status: LimitResetStatus, advice: PendingLimitReset.Advice?) -> String? {
        guard let pending = status.pending else { return nil }
        switch advice {
        case .useNow:
            return L10n.tr("limit_resets.offer.card.use_now", shortDayAndTime(pending.endsAt))
        case .waitForWeeklyReset(let reset):
            return L10n.tr("limit_resets.offer.card.wait", shortDayAndTime(reset))
        case .spendFirst, nil:
            return L10n.tr("limit_resets.offer.card.pending", shortDayAndTime(pending.endsAt))
        }
    }

    /// Explicación del estado de ese restablecimiento en la ventana de detalle
    /// y al pasar el ratón por la línea de la tarjeta.
    static func offerExplanation(_ status: LimitResetStatus, advice: PendingLimitReset.Advice?) -> String? {
        switch status {
        case .none:
            return nil
        case .excluded:
            return L10n.tr("limit_resets.offer.explanation.excluded")
        case .used(let at):
            return at.map { L10n.tr("limit_resets.offer.used_at", dayAndTime($0)) }
                ?? L10n.tr("limit_resets.offer.used")
        case .pending(let pending):
            switch advice {
            case .useNow:
                return L10n.tr("limit_resets.offer.explanation.use_now", dayAndTime(pending.endsAt))
            case .waitForWeeklyReset(let reset):
                return L10n.tr("limit_resets.offer.explanation.wait", dayAndTime(reset))
            case .spendFirst, nil:
                return L10n.tr("limit_resets.offer.explanation.spend_first", dayAndTime(pending.endsAt))
            }
        }
    }

    /// Cuenta en un aviso. El plan distingue dos con el mismo correo.
    static func accountName(_ profile: AccountProfile) -> String {
        profile.plan.map { "\(profile.emailAddress) (\($0.displayName))" } ?? profile.emailAddress
    }

    /// «vie, 25 dic, 8:59».
    static func dayAndTime(_ date: Date) -> String {
        format(date, template: "EEEdMMMjmm")
    }

    /// «vie, 8:59» si es en los próximos días, para que quepa en una línea de
    /// la tarjeta; más adelante el día de la semana no basta.
    private static func shortDayAndTime(_ date: Date, now: Date = Date()) -> String {
        date.timeIntervalSince(now) < 6 * 86_400 ? format(date, template: "EEEjmm") : dayAndTime(date)
    }

    /// Ayuda de la línea de la tarjeta: el desglose y de dónde sale el dato.
    static func help(_ resets: LimitResets?, now: Date = Date()) -> String {
        (rows(resets, now: now) + [L10n.tr("limit_resets.help")]).joined(separator: "\n")
    }

    /// Motivo legible de que la cuenta no tenga restablecimientos.
    private static func reason(_ raw: String?) -> String? {
        switch raw {
        case nil: nil
        case "config_off": L10n.tr("limit_resets.reason.config_off")
        case "tier": L10n.tr("limit_resets.reason.tier")
        case "seat": L10n.tr("limit_resets.reason.seat")
        case "no_grant": L10n.tr("limit_resets.reason.no_grant")
        case "tenure": L10n.tr("limit_resets.reason.tenure")
        default: L10n.tr("limit_resets.reason.other")
        }
    }

    /// El servidor no los enseña a quien pregunta (`surface`, `mobile`,
    /// `cli_version`): depende de la app, no de la cuenta. Hoy solo los
    /// revela a Claude Code y a claude.ai.
    private static func hiddenFromThisApp(_ raw: String?) -> Bool {
        ["surface", "mobile", "cli_version"].contains(raw)
    }

    private static func kindName(_ grant: LimitResetGrant) -> String {
        switch grant.kind {
        case .session: L10n.tr("limit_resets.kind.session")
        case .weekly: L10n.tr("limit_resets.kind.weekly")
        case .full: L10n.tr("limit_resets.kind.full")
        case nil: grant.label.isEmpty ? L10n.tr("limit_resets.kind.other") : grant.label
        }
    }

    private static func format(_ date: Date, template: String) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }
}
