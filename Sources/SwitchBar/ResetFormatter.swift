import SwiftUI
import SwitchBarCore

/// Formato del tiempo que falta para que una ventana de uso se restablezca.
/// El texto de `RelativeDateTimeFormatter` ("dentro de 3 horas") no cabe en las
/// filas del panel y se cortaba; aquí se genera una forma compacta y exacta.
enum ResetFormatter {
    /// "45 min", "3 h 20", "2 d 4 h"; vacío si el reinicio ya pasó.
    ///
    /// `now` se pasa siempre desde un `TimelineView`: SwiftUI no vuelve a
    /// dibujar una vista cuyos datos no cambian, y leer aquí la hora dejaba
    /// la cuenta atrás parada en la del último cambio de porcentaje, a veces
    /// de días antes.
    static func compact(_ date: Date?, now: Date) -> String {
        guard let date, date > now else { return "" }
        return duration(date.timeIntervalSince(now))
    }

    /// Una duración con el mismo formato compacto: "45 min", "3 h 20".
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds <= 0 { return L10n.tr("time.now") }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            return L10n.tr("time.minutes", max(1, minutes))
        }
        let hours = minutes / 60
        if hours < 24 {
            let restMinutes = minutes % 60
            return restMinutes == 0
                ? L10n.tr("time.hours", hours)
                : L10n.tr("time.hours_minutes", hours, restMinutes)
        }
        let days = hours / 24
        let restHours = hours % 24
        return restHours == 0
            ? L10n.tr("time.days", days)
            : L10n.tr("time.days_hours", days, restHours)
    }

    /// Texto largo para el detalle: "quedan 3 h 20 · hoy, 18:09", o
    /// "restablecida ayer, 18:09" si el reinicio ya pasó y aún no se ha
    /// vuelto a leer.
    static func long(_ date: Date?, now: Date) -> String {
        guard let date else { return " " }
        guard date > now else { return L10n.tr("time.was_reset", absolute(date)) }
        return L10n.tr("time.remaining", compact(date, now: now), absolute(date))
    }

    /// Antigüedad de un dato: "ahora mismo", "hace 40 s", "hace 5 min".
    static func since(_ date: Date?, now: Date) -> String {
        guard let date else { return "" }
        let seconds = Int(max(0, now.timeIntervalSince(date)))
        if seconds < 5 { return L10n.tr("time.now_full") }
        if seconds < 60 { return L10n.tr("time.seconds_ago", seconds) }
        let minutes = seconds / 60
        if minutes < 60 { return L10n.tr("time.minutes_ago", minutes) }
        let hours = minutes / 60
        return hours < 24
            ? L10n.tr("time.hours_ago", hours)
            : L10n.tr("time.days_ago", hours / 24)
    }

    /// Fecha y hora concretas, en español.
    static func absolute(_ date: Date?) -> String {
        guard let date else { return "" }
        let f = DateFormatter()
        f.locale = L10n.locale
        f.doesRelativeDateFormatting = true
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: date)
    }
}

/// Texto que depende de la hora («hace 5 min»). Se recalcula solo: dentro de
/// un `Text` corriente se quedaría parado hasta que cambiase otro dato.
struct LiveText: View {
    let text: (Date) -> String

    init(_ text: @escaping (Date) -> String) {
        self.text = text
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            Text(text(context.date))
        }
    }
}
