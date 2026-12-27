import SwiftUI
import SwitchBarCore

/// Tarjeta de Codex en el panel: sus límites tal como los anotó Codex en su
/// último uso en este Mac. Solo informa: SwitchBar no cambia de cuenta de
/// Codex ni lo tiene en cuenta para el cambio automático.
struct CodexCardView: View {
    let limits: CodexLimits
    let email: String?
    let planType: String?
    /// Renovación de la suscripción de ChatGPT, si el usuario la consulta.
    var renewal: RenewalState? = nil

    var body: some View {
        // Cada medio minuto: el reinicio de una ventana y el «hace X» avanzan
        // aunque Codex no escriba nada nuevo.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let current = limits.current(at: context.date)
            VStack(alignment: .leading, spacing: 8) {
                header(current)

                VStack(spacing: 5) {
                    ForEach(Array(current.windows.enumerated()), id: \.offset) { _, window in
                        UsageBar(
                            label: Self.label(for: window),
                            window: UsageWindow(utilization: window.usedPercent, resetsAt: window.resetsAt)
                        )
                    }
                }

                footer(current, now: context.date)

                if let renewal {
                    RenewalLine(state: renewal)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quinary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
    }

    private func header(_ current: CodexLimits) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(verbatim: "Codex")
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
            if let email {
                Text(email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let planType {
                Text(CodexUsage.planDisplayName(planType))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.quaternary))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help(L10n.tr("codex.plan.help"))
            }
            Spacer(minLength: 0)
            if current.limitReached {
                Text(L10n.tr("codex.limit_reached"))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.red.opacity(0.15)))
                    .foregroundStyle(.red)
                    .fixedSize()
            }
        }
    }

    private func footer(_ current: CodexLimits, now: Date) -> some View {
        HStack(spacing: 8) {
            Label(
                L10n.tr("codex.observed", ResetFormatter.since(current.observedAt, now: now)),
                systemImage: "clock"
            )
            .lineLimit(1)
            .foregroundStyle(.tertiary)
            .help(L10n.tr("codex.observed.help"))
            Spacer(minLength: 4)
            if let credits = Self.creditsText(current.credits) {
                Text(credits)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .help(L10n.tr("codex.credits.help"))
            }
        }
        .font(.caption2)
    }

    /// «Semana», «5 horas» y, para otras ventanas, su duración («2 d»).
    static func label(for window: CodexRateWindow) -> String {
        if window.isWeekly { return L10n.tr("usage.week") }
        guard let minutes = window.windowMinutes else { return "—" }
        if minutes == 300 { return L10n.tr("usage.five_hours") }
        return ResetFormatter.duration(TimeInterval(minutes * 60))
    }

    static func creditsText(_ credits: CodexLimits.Credits?) -> String? {
        guard let credits else { return nil }
        if credits.unlimited { return L10n.tr("codex.credits.unlimited") }
        guard credits.hasCredits, let balance = credits.balance, balance >= 1 else { return nil }
        let amount = Int(balance.rounded(.down)).formatted(.number.locale(L10n.locale))
        return L10n.tr("codex.credits", amount)
    }
}
