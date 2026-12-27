import AppKit
import SwiftUI
import SwitchBarCore

/// Ventana de suscripciones, gestionada con AppKit como las demás: en una app
/// sin Dock es la forma fiable de abrirla y traerla al frente.
@MainActor
final class SubscriptionsWindowController: NSObject, NSWindowDelegate {
    static let shared = SubscriptionsWindowController()
    private var window: NSWindow?

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let hosting = NSHostingController(
                rootView: SubscriptionsView(
                    model: SubscriptionsModel.shared,
                    state: AppState.shared,
                    codex: CodexModel.shared
                )
            )
            let w = NSWindow(contentViewController: hosting)
            w.title = L10n.tr("subscriptions.window_title")
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.setContentSize(NSSize(width: 700, height: 760))
            w.contentMinSize = NSSize(width: 600, height: 480)
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("SwitchBarSubscriptionsWindow")
            w.delegate = self
            window = w
            if !w.setFrameUsingName("SwitchBarSubscriptionsWindow") { w.center() }
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        // Al abrirla se quiere ver lo último: una cancelación recién hecha
        // en chatgpt.com, por ejemplo.
        Task { await SubscriptionsModel.shared.refreshChatGPT(maxAge: 10 * 60) }
    }

    func windowWillClose(_ notification: Notification) {
        AppActivation.windowWillClose()
    }
}

struct SubscriptionsView: View {
    @Bindable var model: SubscriptionsModel
    let state: AppState
    @Bindable var codex: CodexModel

    var body: some View {
        // Cada minuto: la cuenta atrás y el plazo para cancelar avanzan solos.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let rows = model.rows(profiles: state.profilesList, codexAccount: codex.account, now: now)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    SubscriptionsSummary(rows: rows, now: now)
                    if rows.isEmpty {
                        Text(L10n.tr("subscriptions.empty"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                    VStack(spacing: 10) {
                        ForEach(rows) { row in
                            SubscriptionRowView(row: row, model: model, now: now)
                                .id(row.id + "\(row.price ?? -1)\(row.state?.date?.timeIntervalSince1970 ?? 0)")
                        }
                    }
                    if codex.isInstalled, codex.includeCodex, !model.chatGPTLookup {
                        chatGPTOffer
                    }
                    if model.chatGPTLookup, let issue = model.chatGPTIssue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    settings
                    notes
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 600, minHeight: 480)
        .background(.background)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.tr("subscriptions.title"))
                .font(.system(size: 22, weight: .semibold))
            Text(L10n.tr("subscriptions.subtitle"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chatGPTOffer: some View {
        HStack(spacing: 12) {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
                .frame(width: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("subscriptions.chatgpt.offer.title"))
                    .font(.system(size: 14, weight: .medium))
                Text(L10n.tr("subscriptions.chatgpt.offer.body"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(L10n.tr("subscriptions.chatgpt.offer.button")) {
                model.chatGPTLookup = true
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L10n.tr("subscriptions.settings.notices"), isOn: $model.renewalNotices)
                .toggleStyle(.switch)
                .controlSize(.small)
            if codex.isInstalled {
                Toggle(L10n.tr("subscriptions.settings.chatgpt"), isOn: $model.chatGPTLookup)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!codex.includeCodex)
                Text(L10n.tr("subscriptions.settings.chatgpt.explanation"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(
                [L10n.tr("subscriptions.notes.estimate"), L10n.tr("subscriptions.notes.cancel"),
                 L10n.tr("subscriptions.notes.toggle"), L10n.tr("subscriptions.notes.prices")],
                id: \.self
            ) { note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Próxima renovación, gasto mensual y lo que se ahorra con lo cancelado.
private struct SubscriptionsSummary: View {
    let rows: [SubscriptionRow]
    let now: Date

    var body: some View {
        let next = rows.first { $0.renewingSeats > 0 && $0.state?.date != nil }
        let priced = rows.filter { $0.price != nil }
        let monthly = priced.reduce(0) { $0 + ($1.price ?? 0) * Double($1.renewingSeats) }
        let savings = priced.reduce(0) { $0 + ($1.price ?? 0) * Double($1.stoppedSeats) }
        let missing = rows.filter { $0.price == nil && $0.renewingSeats > 0 }.count

        HStack(alignment: .top, spacing: 12) {
            stat(
                L10n.tr("subscriptions.summary.next"),
                value: next.flatMap { row in row.state?.date.map { RenewalText.day($0, now: now) } }
                    ?? "—",
                detail: next.flatMap { row in
                    row.state?.date.map { "\(row.shortTitle) · \(RenewalText.countdown($0, now: now))" }
                } ?? L10n.tr("subscriptions.summary.next_none")
            )
            stat(
                L10n.tr("subscriptions.summary.monthly"),
                value: RenewalText.price(monthly),
                detail: missing > 0
                    ? L10n.tr("subscriptions.summary.monthly_missing", missing)
                    : L10n.tr("subscriptions.summary.monthly_detail")
            )
            stat(
                L10n.tr("subscriptions.summary.savings"),
                value: RenewalText.price(savings),
                detail: L10n.tr("subscriptions.summary.savings_detail")
            )
        }
    }

    private func stat(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 20, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.quinary))
    }
}

/// Una suscripción: su fecha, el plazo para cancelar, el precio y lo que el
/// usuario ha decidido.
private struct SubscriptionRowView: View {
    let row: SubscriptionRow
    let model: SubscriptionsModel
    let now: Date

    @State private var editingDate = false
    @State private var draftDate: Date
    @State private var draftPeriod: BillingPeriod
    @State private var price: Double?

    init(row: SubscriptionRow, model: SubscriptionsModel, now: Date) {
        self.row = row
        self.model = model
        self.now = now
        _draftDate = State(initialValue: row.baseState?.date ?? now)
        _draftPeriod = State(initialValue: row.baseState?.period ?? .monthly)
        _price = State(initialValue: row.price)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                DateBadge(state: row.state, now: now)
                VStack(alignment: .leading, spacing: 4) {
                    titleLine
                    Text(RenewalText.status(row.state, now: now))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    if let deadline = RenewalText.deadline(row.state, now: now) {
                        Text(deadline)
                            .font(.caption)
                            .foregroundStyle(isSoon ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    sourceLine
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 8) {
                    priceField
                    if row.provider == .claude, row.seats.count == 1, let seat = row.seats.first {
                        renewToggle(seat, labelled: true)
                    }
                }
            }

            if editingDate {
                dateEditor
            }

            if row.seats.count > 1 {
                seatsList
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSoon ? Color.orange.opacity(0.35) : Color.primary.opacity(0.05), lineWidth: 1)
        )
        .opacity(row.renewingSeats == 0 && row.state != nil ? 0.75 : 1)
    }

    /// Se cobra en los próximos días: aún da tiempo a cancelar.
    private var isSoon: Bool {
        guard row.renewingSeats > 0, let date = row.state?.date else { return false }
        return date > now && date.timeIntervalSince(now) <= SubscriptionsModel.noticeLead
    }

    private var titleLine: some View {
        HStack(spacing: 8) {
            Text(row.title)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            if let plan = row.accountPlan, !plan.isOrganization {
                PlanBadge(plan: plan)
            } else if row.provider == .chatGPT, let name = row.planName {
                Text(name)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.quaternary))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if row.seats.count > 1 {
                Text(L10n.tr("subscriptions.seats", row.seats.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    /// De dónde sale la fecha, con la forma de corregirla si es de Claude.
    /// Los enlaces bajan a su propia línea si no caben junto al texto.
    private var sourceLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                sourceText
                sourceLinks
            }
            VStack(alignment: .leading, spacing: 2) {
                sourceText
                HStack(spacing: 8) { sourceLinks }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var sourceText: some View {
        switch (row.provider, row.state?.source) {
        case (.claude, .estimate?):
            Text(
                row.createdAt.map { L10n.tr("subscriptions.source.estimate", RenewalText.day($0, now: .distantFuture)) }
                    ?? L10n.tr("subscriptions.source.estimate_undated")
            )
            .fixedSize(horizontal: false, vertical: true)
        case (.claude, .user?):
            Text(L10n.tr("subscriptions.source.user"))
        case (.chatGPT, _):
            if let fetched = model.ledger.chatGPT?.fetchedAt {
                // «vor 5 Min.» ya acaba en punto: no se repite.
                LiveText { now in
                    let text = L10n.tr("subscriptions.source.server", ResetFormatter.since(fetched, now: now))
                    return text.hasSuffix("..") ? String(text.dropLast()) : text
                }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var sourceLinks: some View {
        if row.provider == .claude, !editingDate, let source = row.state?.source {
            switch source {
            case .estimate:
                Button(L10n.tr("subscriptions.edit.fix")) { startEditing() }
                    .buttonStyle(.link)
            case .user:
                Button(L10n.tr("subscriptions.edit.change")) { startEditing() }
                    .buttonStyle(.link)
            case .server:
                EmptyView()
            }
        }
        Button(L10n.tr("subscriptions.open_billing")) { openBilling() }
            .buttonStyle(.link)
    }

    private var priceField: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 4) {
                Text(verbatim: "$")
                    .foregroundStyle(.secondary)
                TextField("—", value: $price, format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .onSubmit(savePrice)
                    .onChange(of: price) { savePrice() }
                Text(row.isOrganization ? L10n.tr("subscriptions.price.per_seat") : L10n.tr("subscriptions.price.per_month"))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .font(.callout)
            Text(row.priceIsListPrice ? L10n.tr("subscriptions.price.list") : L10n.tr("subscriptions.price.yours"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .opacity(row.price == nil ? 0 : 1)
        }
        .help(L10n.tr("subscriptions.price.help"))
    }

    private func savePrice() {
        let list = row.provider == .claude
            ? ListPrice.claude(row.accountPlan)
            : ListPrice.chatGPT(model.ledger.chatGPT?.plan)
        // Escribir el precio de lista equivale a dejarlo vacío.
        let custom = price.flatMap { $0 == list ? nil : $0 }
        model.setPrice(custom, forKey: row.id)
    }

    private func renewToggle(_ seat: SubscriptionRow.Seat, labelled: Bool) -> some View {
        let renews = seat.state.map { $0.kind != .cancelled && $0.kind != .ended } ?? true
        let serverEnded = seat.state?.kind == .ended && model.ledger.cancellations[seat.id] == nil
        return Toggle(isOn: Binding(
            get: { renews },
            set: { model.setCancelled(!$0, profile: seat.profile) }
        )) {
            Text(L10n.tr("subscriptions.renews_toggle"))
                .font(.caption)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .labelsHidden(!labelled)
        .disabled(seat.state == nil || serverEnded)
        .help(L10n.tr("subscriptions.renews_toggle.help"))
    }

    private var seatsList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(row.seats) { seat in
                HStack(spacing: 8) {
                    Circle()
                        .fill(seat.state.map(SubscriptionRow.renews) == false ? Color.secondary.opacity(0.4) : Color.green.opacity(0.8))
                        .frame(width: 6, height: 6)
                    Text(seat.profile.emailAddress)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let state = seat.state, state.kind == .cancelled || state.kind == .ended {
                        Text(RenewalText.cardLine(state, now: now) ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    renewToggle(seat, labelled: false)
                }
            }
        }
        .padding(.leading, 66)
    }

    private var dateEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                DatePicker(L10n.tr("subscriptions.edit.date"), selection: $draftDate, displayedComponents: .date)
                    .datePickerStyle(.field)
                    .fixedSize()
                Picker("", selection: $draftPeriod) {
                    Text(L10n.tr("subscriptions.edit.monthly")).tag(BillingPeriod.monthly)
                    Text(L10n.tr("subscriptions.edit.yearly")).tag(BillingPeriod.yearly)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
                Spacer()
                if row.state?.source == .user {
                    Button(L10n.tr("subscriptions.edit.use_estimate")) {
                        model.clearConfirmation(forKey: row.id)
                        editingDate = false
                    }
                }
                Button(L10n.tr("subscriptions.edit.close")) { editingDate = false }
                Button(L10n.tr("subscriptions.edit.save")) {
                    model.confirmRenewal(composedDate, period: draftPeriod, forKey: row.id, createdAt: row.createdAt)
                    editingDate = false
                }
                .keyboardShortcut(.defaultAction)
            }
            Text(L10n.tr("subscriptions.edit.hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 66)
    }

    private func startEditing() {
        draftDate = row.baseState?.date ?? now
        draftPeriod = row.baseState?.period ?? .monthly
        editingDate = true
    }

    /// El día elegido, a la hora del cobro estimado (la del alta): claude.ai
    /// solo enseña el día, y el plazo de 24 h para cancelar depende de la hora.
    private var composedDate: Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: draftDate)
        let reference = row.baseState?.date ?? row.createdAt
        if let reference {
            let time = calendar.dateComponents([.hour, .minute, .second], from: reference)
            components.hour = time.hour
            components.minute = time.minute
            components.second = time.second
        } else {
            components.hour = 12
        }
        return calendar.date(from: components) ?? draftDate
    }

    private func openBilling() {
        let address = row.provider == .claude
            ? "https://claude.ai/settings/billing"
            : "https://chatgpt.com/#settings"
        if let url = URL(string: address) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Hoja de calendario con el día de la renovación (o del final del servicio).
private struct DateBadge: View {
    let state: RenewalState?
    let now: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(month)
                .font(.system(size: 10, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(tint)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                if state?.isEstimate == true {
                    Text(verbatim: "≈")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(day)
                    .font(.system(size: 22, weight: .semibold))
                    .monospacedDigit()
                    .strikethrough(state?.kind == .ended)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 52, height: 56)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.background))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .help(state.map(RenewalText.cardHelp) ?? "")
    }

    private var month: String {
        state?.date.map(RenewalText.monthShort) ?? "—"
    }

    private var day: String {
        state?.date.map(RenewalText.dayNumber) ?? "?"
    }

    private var tint: Color {
        guard let state, let date = state.date else { return .gray }
        switch state.kind {
        case .renews, .paymentIssue:
            return date > now && date.timeIntervalSince(now) <= SubscriptionsModel.noticeLead ? .orange : .accentColor
        case .cancelled, .ended:
            return .gray
        }
    }
}

private extension View {
    @ViewBuilder
    func labelsHidden(_ hidden: Bool) -> some View {
        if hidden { labelsHidden() } else { self }
    }
}
