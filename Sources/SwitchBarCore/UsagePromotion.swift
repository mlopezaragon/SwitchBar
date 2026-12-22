import Foundation

/// Temporada en la que Anthropic descuenta solo una parte de lo que se usa.
///
/// El mismo trabajo suma menos puntos mientras dura, así que un ritmo medido
/// fuera de ella no vale tal cual dentro, ni al revés: el ritmo habitual sale
/// de una semana de lecturas y tardaría días en ponerse al día.
public struct UsagePromotion: Sendable, Equatable {
    public var startsAt: Date
    public var endsAt: Date
    /// Lo que cuenta cada punto de uso mientras dura.
    public var cost: Double

    public init(startsAt: Date, endsAt: Date, cost: Double) {
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.cost = cost
    }

    /// El uso cuenta la mitad en todos los límites del 21 de diciembre de
    /// 2026 a las 11:00 al 3 de enero de 2027 a las 16:00, hora del Pacífico.
    /// https://support.claude.com/en/articles/19096155-holiday-2026-usage-promotion
    public static let holiday2026 = UsagePromotion(
        startsAt: ISO8601.parse("2026-12-21T19:00:00Z")!,
        endsAt: ISO8601.parse("2027-01-04T00:00:00Z")!,
        cost: 0.5
    )

    public static let all = [holiday2026]

    /// Lo que cuenta un punto de uso en ese momento: 1 fuera de promociones.
    public static func cost(at date: Date) -> Double {
        all.first { $0.startsAt <= date && date < $0.endsAt }?.cost ?? 1
    }

    /// Por cuánto hay que multiplicar los puntos gastados en `then` para
    /// saber cuántos sumaría ahora el mismo trabajo.
    static func scale(from then: Date, to now: Date) -> Double {
        cost(at: now) / cost(at: then)
    }
}
