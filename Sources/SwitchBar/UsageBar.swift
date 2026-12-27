import SwiftUI
import SwitchBarCore

/// Barra fina de uso con etiqueta, porcentaje y reseteo relativo.
struct UsageBar: View {
    let label: String
    let window: UsageWindow?
    /// Tope personal (0–100) en cuentas compartidas; dibuja una marca en la barra.
    var cap: Double? = nil
    /// Anthropic no informa del consumo de esta ventana aunque el plan la
    /// tenga: se dice en vez de pintar una barra vacía.
    var unreported: Bool = false

    private func fraction(_ window: UsageWindow?) -> Double {
        guard let u = window?.utilization else { return 0 }
        return min(max(u / 100, 0), 1)
    }

    /// Utilización relativa al tope personal (si lo hay) para elegir el color.
    private func effectiveUtilization(_ window: UsageWindow?) -> Double? {
        guard let u = window?.utilization else { return nil }
        guard let cap, cap > 0, cap < 100 else { return u }
        return min(100, u / cap * 100)
    }

    private func fillColor(_ window: UsageWindow?) -> Color {
        guard let u = effectiveUtilization(window) else { return .secondary }
        if u >= 90 { return .red }
        if u >= 75 { return .orange }
        return .accentColor
    }

    var body: some View {
        // El tiempo que falta avanza aunque el porcentaje no cambie.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            row(window?.current(at: context.date), now: context.date)
        }
    }

    private func row(_ window: UsageWindow?, now: Date) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)

            if window == nil && unreported {
                Text(L10n.tr("usage.unreported"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(L10n.tr("usage.unreported.help"))
            } else {
                bar(window)

                Text(window.map { "\(Int($0.utilization.rounded())) %" } ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(window == nil ? .tertiary : .primary)
                    .frame(width: 38, alignment: .trailing)

                Text(ResetFormatter.compact(window?.resetsAt, now: now))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 46, alignment: .trailing)
                    .lineLimit(1)
                    .help(ResetFormatter.long(window?.resetsAt, now: now))
            }
        }
    }

    private func bar(_ window: UsageWindow?) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                Capsule()
                    .fill(fillColor(window))
                    .frame(width: max(4, geo.size.width * fraction(window)))
                    .opacity(window == nil ? 0 : 1)
            }
            // La marca del tope sobresale de la barra a propósito, así que
            // se dibuja como superposición: dentro del ZStack su altura
            // mandaría sobre la de las cápsulas y engordaría la barra al
            // doble solo en las cuentas con tope personal.
            .overlay(alignment: .leading) {
                if let cap, cap > 0, cap < 100 {
                    Rectangle()
                        .fill(.secondary)
                        .frame(width: 1.5, height: 8)
                        .offset(x: geo.size.width * cap / 100)
                        .help(L10n.tr("usage.personal_cap", Int(cap)))
                }
            }
        }
        .frame(height: 4)
    }
}
