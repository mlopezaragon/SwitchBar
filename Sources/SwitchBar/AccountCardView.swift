import SwiftUI
import SwitchBarCore

/// Tarjeta de una cuenta en el panel: estado, correo, barras de uso y cambio con un clic.
struct AccountCardView: View {
    let profile: AccountProfile
    let usage: UsageSnapshot?
    let isActive: Bool
    /// Los datos son demasiado viejos para fiarse de ellos. Se dice en la
    /// tarjeta porque un porcentaje de hace horas parece actual y no lo es:
    /// el cambio automático tampoco cuenta con esa cuenta mientras tanto.
    var isUsageStale: Bool = false
    /// Anthropic está limitando la renovación de su sesión. Se distingue de
    /// unos datos simplemente viejos porque el usuario puede resolverlo.
    var isRenewalBlocked: Bool = false
    /// Lleva tanto tiempo sin actualizarse que conviene ofrecer la salida
    /// manual: volver a conectarla emite credenciales nuevas al instante.
    var suggestsReconnect: Bool = false
    /// Destino del cambio automático si la activa llegara ahora a un límite.
    var isNextAutoSwitch: Bool = false
    /// Próxima renovación de su suscripción, o hasta cuándo sigue activa.
    var renewal: RenewalState? = nil
    /// Restablecimiento gratuito de la cuenta, y qué conviene hacer con él.
    var limitReset: LimitResetStatus = .none
    var limitResetAdvice: PendingLimitReset.Advice? = nil
    let onSwitch: () -> Void
    let onReconnect: () -> Void

    @State private var hovering = false

    private var statusColor: Color {
        if profile.needsLogin { return .orange }
        return isActive ? .green : Color.secondary.opacity(0.5)
    }

    var body: some View {
        Button(action: {
            if profile.needsLogin {
                onReconnect()
            } else if !isActive {
                onSwitch()
            }
        }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(profile.emailAddress)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let plan = profile.plan {
                        PlanBadge(
                            plan: plan,
                            organizationName: profile.organizationName,
                            fiveHourLimitRemoved: usage?.fiveHourLimitRemoved
                        )
                    }
                    Spacer()
                    if isActive {
                        Text(L10n.tr("account.active"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.green.opacity(0.15)))
                            .foregroundStyle(.green)
                    } else if profile.needsLogin {
                        Text(L10n.tr("account.login"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                            .foregroundStyle(.orange)
                    } else if hovering {
                        Text(L10n.tr("account.change"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else if isNextAutoSwitch {
                        NextAutoSwitchBadge()
                    }
                }

                VStack(spacing: 5) {
                    // Una Ultra verificada no tiene límite de 5 h: no hay
                    // barra que enseñar, igual que en claude.ai.
                    if profile.showsFiveHourLimit(usage) {
                        UsageBar(label: L10n.tr("usage.five_hours"), window: usage?.fiveHour, cap: profile.sharedFiveHourCap)
                    }
                    UsageBar(label: L10n.tr("usage.week"), window: usage?.sevenDay, cap: profile.sharedWeeklyCap,
                             unreported: usage?.weeklyLimitUnreported == true)
                    UsageBar(label: L10n.tr("usage.fable"), window: usage?.sevenDayOpus, cap: profile.sharedWeeklyCap)
                }
                .opacity(isUsageStale ? 0.55 : 1)

                if let resets = LimitResetText.summary(usage?.limitResets) {
                    Label(resets, systemImage: "arrow.counterclockwise")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .opacity(isUsageStale ? 0.55 : 1)
                        .help(LimitResetText.help(usage?.limitResets))
                }

                if let line = LimitResetText.offerLine(limitReset, advice: limitResetAdvice) {
                    Label(line, systemImage: "gift")
                        .font(.caption2)
                        .foregroundStyle(
                            limitResetAdvice == .useNow ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .help(LimitResetText.offerExplanation(limitReset, advice: limitResetAdvice) ?? "")
                }

                if let renewal {
                    RenewalLine(state: renewal)
                }

                if suggestsReconnect {
                    // La espera puede ser larga y no depende de la app, pero
                    // reconectar la cuenta la arregla al instante: el botón
                    // va aquí mismo, junto al dato que delata el problema.
                    HStack(spacing: 8) {
                        Label {
                            LiveText { now in
                                isRenewalBlocked
                                    ? L10n.tr("usage.renewal_blocked.short")
                                    : L10n.tr("usage.stale", ResetFormatter.since(usage?.fetchedAt, now: now))
                            }
                        } icon: {
                            Image(systemName: "exclamationmark.arrow.circlepath")
                        }
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        Spacer(minLength: 4)
                        Button(L10n.tr("account.login_again")) {
                            onReconnect()
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .font(.caption2.weight(.semibold))
                    }
                } else if isUsageStale, let fetchedAt = usage?.fetchedAt {
                    Label {
                        LiveText { L10n.tr("usage.stale", ResetFormatter.since(fetchedAt, now: $0)) }
                    } icon: {
                        Image(systemName: "clock.badge.exclamationmark")
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hovering && !isActive ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.quinary))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isActive ? Color.green.opacity(0.35) : Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Señala la cuenta a la que iría el cambio automático.
struct NextAutoSwitchBadge: View {
    var body: some View {
        Text(L10n.tr("account.next"))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            .foregroundStyle(Color.accentColor)
            .fixedSize()
            .help(L10n.tr("account.next.help"))
    }
}

/// Línea de renovación de una suscripción en las tarjetas del panel.
struct RenewalLine: View {
    let state: RenewalState

    var body: some View {
        // Los días que faltan cambian aunque la fecha siga siendo la misma.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let line = RenewalText.cardLine(state, now: context.date) {
                Label(line, systemImage: icon(at: context.date))
                    .font(.caption2)
                    .lineLimit(1)
                    .foregroundStyle(style(at: context.date))
                    .help(RenewalText.cardHelp(state))
            }
        }
    }

    /// Se renueva en los próximos días: es cuando aún da tiempo a cancelar.
    private func isSoon(at now: Date) -> Bool {
        guard state.kind == .renews, let date = state.date else { return false }
        return date.timeIntervalSince(now) <= SubscriptionsModel.noticeLead
    }

    private func icon(at now: Date) -> String {
        switch state.kind {
        case .renews: isSoon(at: now) ? "calendar.badge.exclamationmark" : "calendar"
        case .paymentIssue: "creditcard.trianglebadge.exclamationmark"
        case .cancelled: "calendar.badge.minus"
        case .ended: "xmark.circle"
        }
    }

    private func style(at now: Date) -> AnyShapeStyle {
        switch state.kind {
        case .renews: isSoon(at: now) ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary)
        case .paymentIssue: AnyShapeStyle(.orange)
        case .cancelled, .ended: AnyShapeStyle(.secondary)
        }
    }
}
