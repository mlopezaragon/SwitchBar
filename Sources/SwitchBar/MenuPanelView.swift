import SwiftUI
import SwitchBarCore

/// Panel desplegable de la barra de menús.
struct MenuPanelView: View {
    @Bindable var state: AppState
    private let codex = CodexModel.shared
    private let subscriptions = SubscriptionsModel.shared
    /// Altura real de las tarjetas, para que el panel se ajuste a ellas
    /// mientras quepan y se desplace cuando no.
    @State private var cardsHeight: CGFloat = 0
    /// Altura real del panel, para ajustar la ventana cuando encoge.
    @State private var panelHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            AnthropicStatusBanner(
                snapshot: state.anthropicStatus,
                unavailable: state.anthropicStatusUnavailable,
                checking: state.isCheckingAnthropicStatus,
                compact: true,
                openOfficialPage: state.openAnthropicStatusPage
            )

            if let unsaved = state.activeUnsaved {
                unsavedBanner(unsaved)
            }

            if state.profilesList.isEmpty && state.activeUnsaved == nil {
                emptyState
            }

            if !state.profilesList.isEmpty {
                accountCards
            }

            if let limits = codex.visibleLimits {
                CodexCardView(
                    limits: limits,
                    email: codex.limitsEmail,
                    planType: limits.planType ?? codex.account?.planType,
                    renewal: subscriptions.chatGPTState(for: codex.account)
                )
            }

            if let forecast = state.coverageForecast {
                Label(CoverageText.summary(forecast), systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(CoverageText.isUrgent(forecast) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .help(L10n.tr("forecast.explanation"))
            }

            TodayUsageRow(model: TokenUsageModel.shared)

            SubscriptionsPanelRow(
                next: subscriptions.nextRenewal(profiles: state.profilesList, codexAccount: codex.account)
            )

            Button {
                DetailWindowController.shared.show()
                state.beginAddAccount()
            } label: {
                Label(L10n.tr("account.add"), systemImage: "plus")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            if let message = state.infoMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice = state.autoSwitchMonitoringNotice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let notice = state.usageRefreshNotice {
                Label(notice, systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = state.lastError {
                Label {
                    Text(error)
                        .lineLimit(4)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            footer
        }
        .padding(12)
        .frame(width: 360)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
            panelHeight = $0
        }
        .background(PanelWindowFitter(height: panelHeight))
        .onAppear {
            state.refreshIfStale()
            codex.refresh()
        }
    }

    /// Las tarjetas se desplazan en vez de crecer sin fin. El panel no tiene
    /// más espacio que la pantalla: con seis o siete cuentas, las últimas
    /// tarjetas y el botón de añadir quedaban fuera de su borde, como si
    /// hubiera un límite de cuentas.
    private var accountCards: some View {
        let next = state.nextAutoSwitchTarget
        return ScrollView {
            VStack(spacing: 10) {
                ForEach(state.profilesList) { profile in
                    AccountCardView(
                        profile: profile,
                        usage: state.usageByAccount[profile.id],
                        isActive: profile.id == state.activeProfileID,
                        isUsageStale: state.isUsageStale(
                            for: profile.id
                        ),
                        isRenewalBlocked: state.isRenewalBlocked(
                            for: profile.id
                        ),
                        suggestsReconnect: state.suggestsReconnect(
                            for: profile.id
                        ),
                        isNextAutoSwitch: profile.id == next,
                        renewal: subscriptions.state(for: profile, among: state.profilesList),
                        limitReset: state.limitResetStatus(for: profile),
                        limitResetAdvice: state.limitResetAdvice(for: profile),
                        onSwitch: { state.switchTo(profile.id) },
                        onReconnect: {
                            DetailWindowController.shared.show()
                            state.beginReconnect(profile)
                        }
                    )
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                cardsHeight = $0
            }
        }
        .frame(height: min(cardsHeight, maxCardsHeight))
    }

    /// Espacio para las tarjetas: la pantalla menos lo que ocupan la
    /// cabecera, los avisos, la tarjeta de Codex y el pie del panel.
    private var maxCardsHeight: CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 800
        let codexCard: CGFloat = codex.visibleLimits == nil ? 0 : 128
        return max(240, visible - 356 - codexCard)
    }

    private var header: some View {
        HStack {
            Text("SwitchBar")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            if state.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            } else if let last = state.lastRefreshAt {
                LiveText { ResetFormatter.since(last, now: $0) }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Button {
                Task { await state.refreshAll(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.tr("usage.refresh_now"))
        }
    }

    private func unsavedBanner(_ identity: AccountIdentity) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("account.unsaved"))
                    .font(.caption.weight(.semibold))
                Text(identity.emailAddress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L10n.tr("account.save")) { state.captureActive() }
                .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.08)))
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text(L10n.tr("account.empty.title"))
                .font(.callout.weight(.medium))
            Text(L10n.tr("account.empty.explanation"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Toggle(isOn: $state.autoSwitchEnabled) {
                Text(L10n.tr("auto_switch.label"))
                    .font(.caption)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Spacer()

            if state.canUndo {
                Button(L10n.tr("action.undo")) { state.undo() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                DetailWindowController.shared.show()
            } label: {
                Image(systemName: "rectangle.expand.diagonal")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.tr("action.open_details"))

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.tr("action.quit"))
        }
    }

}

/// Consumo de hoy en todas las cuentas; abre la ventana de consumo.
private struct TodayUsageRow: View {
    let model: TokenUsageModel
    @State private var hovering = false

    var body: some View {
        let today = model.report(.today, account: nil).total
        Button {
            UsageWindowController.shared.show()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                if model.ledger.buckets.isEmpty, model.isReadingHistory || !model.ledger.hasScanned {
                    Text(L10n.tr("usage_stats.menu.reading"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let progress = model.scanProgress {
                        Text(UsageFormat.percent(progress))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText(value: progress))
                    }
                } else {
                    Text(L10n.tr("usage_stats.menu.today"))
                    Spacer()
                    Text(L10n.tr("usage_stats.menu.tokens", UsageFormat.tokens(today.counts.total)))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(value: Double(today.counts.total)))
                    Text(UsageFormat.cost(today.cost))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: today.cost))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(.smooth, value: today.cost)
        .help(L10n.tr("usage_stats.open"))
    }
}

/// Próxima renovación de una suscripción; abre la ventana de suscripciones.
private struct SubscriptionsPanelRow: View {
    let next: SubscriptionRow?
    @State private var hovering = false

    var body: some View {
        Button {
            SubscriptionsWindowController.shared.show()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(L10n.tr("subscriptions.menu.title"))
                Spacer()
                if let next, let date = next.state?.date {
                    Text(
                        next.state?.isEstimate == true
                            ? L10n.tr("subscriptions.menu.next_estimate", next.shortTitle, RenewalText.day(date))
                            : L10n.tr("subscriptions.menu.next", next.shortTitle, RenewalText.day(date))
                    )
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(RenewalText.countdown(date, now: context.date))
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(L10n.tr("subscriptions.open"))
    }
}

/// Encoge la ventana del panel hasta la altura del contenido. La ventana de
/// MenuBarExtra crece cuando aparece un aviso, pero no vuelve a encoger
/// cuando desaparece (el binario se enlaza con el SDK de macOS 14 y el
/// sistema mantiene ese comportamiento antiguo): el panel quedaba centrado
/// en una ventana más alta, con franjas vacías arriba y abajo.
private struct PanelWindowFitter: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> FitterView {
        FitterView()
    }

    func updateNSView(_ view: FitterView, context: Context) {
        view.height = height
        view.fitWindow()
    }

    final class FitterView: NSView {
        var height: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            fitWindow()
        }

        /// Solo encoge: crecer ya lo hace SwiftUI. El borde superior no se
        /// mueve, para que el panel siga pegado a la barra de menús.
        func fitWindow() {
            guard let window, height > 0 else { return }
            let content = window.contentRect(forFrameRect: window.frame)
            guard content.height > height + 0.5 else { return }
            let fitted = NSRect(
                x: content.minX,
                y: content.maxY - height,
                width: content.width,
                height: height
            )
            window.setFrame(window.frameRect(forContentRect: fitted), display: true)
        }
    }
}
