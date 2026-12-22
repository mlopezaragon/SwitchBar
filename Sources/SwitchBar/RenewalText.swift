import Foundation
import SwitchBarCore

/// Textos de las renovaciones: fechas cortas, cuenta atrás y avisos.
enum RenewalText {
    /// «21 dic». Con el año solo si queda lejos (renovaciones anuales).
    static func day(_ date: Date, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        let far = abs(date.timeIntervalSince(now)) > 180 * 24 * 3600
        f.setLocalizedDateFormatFromTemplate(far ? "dMMMy" : "dMMM")
        return f.string(from: date)
    }

    /// «sáb, 21 dic, 17:34».
    static func dayAndTime(_ date: Date, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        let far = abs(date.timeIntervalSince(now)) > 180 * 24 * 3600
        f.setLocalizedDateFormatFromTemplate(far ? "EEEdMMMyjmm" : "EEEdMMMjmm")
        return f.string(from: date)
    }

    /// Número del día y mes abreviado, para el calendario de la ventana.
    static func dayNumber(_ date: Date) -> String {
        String(Calendar.current.component(.day, from: date))
    }

    static func monthShort(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.setLocalizedDateFormatFromTemplate("MMM")
        return f.string(from: date).replacingOccurrences(of: ".", with: "")
    }

    /// «hoy», «mañana», «en 7 días», «ayer», «hace 2 días».
    static func countdown(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day ?? 0
        switch days {
        case 0: return L10n.tr("subscriptions.countdown.today")
        case 1: return L10n.tr("subscriptions.countdown.tomorrow")
        case 2...: return L10n.tr("subscriptions.countdown.days", days)
        case -1: return L10n.tr("subscriptions.countdown.yesterday")
        default: return L10n.tr("subscriptions.countdown.days_ago", -days)
        }
    }

    /// Línea de la tarjeta del panel.
    static func cardLine(_ state: RenewalState, now: Date = Date()) -> String? {
        switch state.kind {
        case .renews:
            guard let date = state.date else { return nil }
            let (shown, left) = (day(date, now: now), countdown(date, now: now))
            return state.isEstimate
                ? L10n.tr("subscriptions.card.renews_estimate", shown, left)
                : L10n.tr("subscriptions.card.renews", shown, left)
        case .paymentIssue:
            return L10n.tr("subscriptions.card.payment_issue")
        case .cancelled:
            guard let date = state.date else { return L10n.tr("subscriptions.card.cancelled_undated") }
            return L10n.tr("subscriptions.card.cancelled", day(date, now: now))
        case .ended:
            guard let date = state.date else { return L10n.tr("subscriptions.card.ended_undated") }
            return L10n.tr("subscriptions.card.ended", day(date, now: now))
        }
    }

    /// Explicación al pasar el ratón por la línea de la tarjeta.
    static func cardHelp(_ state: RenewalState) -> String {
        switch (state.kind, state.source) {
        case (.renews, .estimate), (.paymentIssue, .estimate):
            return L10n.tr("subscriptions.card.help.estimate")
        case (.renews, _), (.paymentIssue, _):
            return L10n.tr("subscriptions.card.help.exact")
        case (.cancelled, _):
            return L10n.tr("subscriptions.card.help.cancelled")
        case (.ended, _):
            return L10n.tr("subscriptions.card.help.ended")
        }
    }

    /// Estado de una fila de la ventana de suscripciones.
    static func status(_ state: RenewalState?, now: Date = Date()) -> String {
        guard let state else { return L10n.tr("subscriptions.status.unknown") }
        switch state.kind {
        case .renews, .paymentIssue:
            guard let date = state.date else { return L10n.tr("subscriptions.status.unknown") }
            let (shown, left) = (dayAndTime(date, now: now), countdown(date, now: now))
            let text = state.isEstimate
                ? L10n.tr("subscriptions.status.renews_estimate", shown, left)
                : L10n.tr("subscriptions.status.renews", shown, left)
            return state.kind == .paymentIssue
                ? text + " · " + L10n.tr("subscriptions.card.payment_issue")
                : text
        case .cancelled:
            guard let date = state.date else { return L10n.tr("subscriptions.card.cancelled_undated") }
            return L10n.tr("subscriptions.status.cancelled", dayAndTime(date, now: now), countdown(date, now: now))
        case .ended:
            guard let date = state.date else { return L10n.tr("subscriptions.card.ended_undated") }
            return L10n.tr("subscriptions.card.ended", day(date, now: now))
        }
    }

    /// «Para no pagar el mes siguiente, cancela antes del vie, 20 dic, 17:34».
    static func deadline(_ state: RenewalState?, now: Date = Date()) -> String? {
        guard let state, let deadline = state.cancelDeadline else { return nil }
        if deadline <= now { return L10n.tr("subscriptions.deadline.passed") }
        let shown = dayAndTime(deadline, now: now)
        return state.period == .yearly
            ? L10n.tr("subscriptions.deadline.year", shown)
            : L10n.tr("subscriptions.deadline.month", shown)
    }

    /// Nombre de una suscripción en un aviso: «ana@ejemplo.com (Ultra)»,
    /// «Team · Ejemplo (5 plazas)», «ChatGPT Pro (Codex)».
    static func noticeName(_ row: SubscriptionRow) -> String {
        switch row.provider {
        case .chatGPT:
            return L10n.tr("subscriptions.notice.name.chatgpt", row.planName ?? "ChatGPT")
        case .claude:
            if row.seats.count > 1 {
                return L10n.tr("subscriptions.notice.name.seats", row.title, row.renewingSeats, row.seats.count)
            }
            if let plan = row.planName {
                return "\(row.title) (\(plan))"
            }
            return row.title
        }
    }

    static func noticeBody(row: SubscriptionRow, state: RenewalState, now: Date) -> String {
        guard let date = state.date else { return noticeName(row) }
        let name = noticeName(row)
        let when = dayAndTime(date, now: now)
        guard let deadline = state.cancelDeadline, deadline > now else {
            return L10n.tr("subscriptions.notice.body.late", name, when)
        }
        let limit = dayAndTime(deadline, now: now)
        return state.isEstimate
            ? L10n.tr("subscriptions.notice.body.estimate", name, when, limit)
            : L10n.tr("subscriptions.notice.body", name, when, limit)
    }

    /// «200 $», con los decimales justos.
    static func price(_ amount: Double) -> String {
        amount.formatted(
            .currency(code: "USD")
                .precision(.fractionLength(amount.rounded() == amount ? 0 : 2))
                .locale(L10n.locale)
        )
    }
}
