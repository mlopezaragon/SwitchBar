import SwiftUI
import SwitchBarCore

/// Anillo de progreso grande para la ventana de detalle.
struct UsageRing: View {
    let label: String
    let window: UsageWindow?
    /// Anthropic no informa del consumo de esta ventana aunque el plan la
    /// tenga: se dice en vez de dejar el anillo vacío.
    var unreported: Bool = false

    private func fraction(_ window: UsageWindow?) -> Double {
        guard let u = window?.utilization else { return 0 }
        return min(max(u / 100, 0), 1)
    }

    private func ringColor(_ window: UsageWindow?) -> Color {
        guard let u = window?.utilization else { return .secondary }
        if u >= 90 { return .red }
        if u >= 75 { return .orange }
        return .accentColor
    }

    var body: some View {
        // El tiempo que falta avanza aunque el porcentaje no cambie: sin
        // esto se quedaba en el del último dibujo, a veces de días antes.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ring(window?.current(at: context.date), now: context.date)
        }
        .frame(minWidth: 110)
        .help(window == nil && unreported ? L10n.tr("usage.unreported.help") : "")
    }

    private func ring(_ window: UsageWindow?, now: Date) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(.quaternary, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: fraction(window))
                    .stroke(ringColor(window), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: fraction(window))
                Text(window.map { "\(Int($0.utilization.rounded())) %" } ?? "—")
                    .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
            }
            .frame(width: 68, height: 68)

            VStack(spacing: 2) {
                Text(label)
                    .font(.caption.weight(.medium))
                Text(window == nil && unreported
                     ? L10n.tr("usage.unreported")
                     : ResetFormatter.long(window?.resetsAt, now: now))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
