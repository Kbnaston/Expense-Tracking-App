import SwiftUI

/// The Pebble Plus offer. Always has a clear way out ("Not now"), shows exactly what renews
/// and when, and links to the Terms and Privacy Policy, as the App Store requires.
struct PaywallView: View {
    /// The feature the user tapped to get here, shown first.
    var highlight: PlusFeature?

    @Environment(\.dismiss) private var dismiss
    @Environment(PlusStore.self) private var store
    @State private var selectedID = PlusStore.ProductID.yearly
    @State private var working = false
    @State private var showError = false

    private var selected: PlusStore.Plan? { store.plans.first { $0.id == selectedID } ?? store.plans.first }

    private var features: [PlusFeature] {
        guard let highlight else { return PlusFeature.allCases }
        return [highlight] + PlusFeature.allCases.filter { $0 != highlight }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 26) {
                    header
                    featureList
                    if store.plans.isEmpty {
                        if store.isLoading {
                            ProgressView().padding()
                        } else {
                            Text("Pebble Plus isn't available right now. Please try again later.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                    } else {
                        planPicker
                        buyButton
                    }
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
            }
            .background(Theme.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") { dismiss() }
                }
            }
            .alert("Pebble Plus", isPresented: $showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
            .task { if store.plans.isEmpty { await store.loadProducts() } }
            .onChange(of: store.isPlus) { _, unlocked in if unlocked { dismiss() } }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            PebbleMark(size: 76)
            Text("Pebble Plus")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text(highlight.map { "\($0.title) is part of Pebble Plus." } ?? "Do more with your money, in less time.")
                .font(.title3.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(features) { feature in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: feature.symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.title).font(.body.weight(.semibold))
                        Text(feature.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Label("Everyday budgeting, bills, alerts and export stay free.", systemImage: "checkmark.seal")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var planPicker: some View {
        VStack(spacing: 10) {
            ForEach(store.plans) { plan in
                let isSelected = plan.id == selected?.id
                Button { selectedID = plan.id } label: {
                    HStack(spacing: 14) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? Theme.accent : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(plan.title).font(.body.weight(.semibold))
                                if let badge = plan.badge {
                                    Text(badge)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(Theme.accent, in: Capsule())
                                }
                            }
                            Text(plan.trial.map { "\($0), then \(plan.detail.lowercasedFirst)" } ?? plan.detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(plan.price).font(.body.weight(.semibold)).monospacedDigit()
                    }
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            if store.isTestMode {
                Label("Test mode: no real payment. The products aren't on the App Store yet.", systemImage: "hammer")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var buyButton: some View {
        Button {
            guard let plan = selected else { return }
            working = true
            Task {
                let unlocked = await store.purchase(plan)
                working = false
                if !unlocked, store.errorMessage != nil { showError = true }
            }
        } label: {
            Group {
                if working { ProgressView().tint(.white) } else { Text(buyTitle) }
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(working || selected == nil)
    }

    private var buyTitle: String {
        guard let plan = selected else { return "Continue" }
        if let trial = plan.trial { return "Start \(trial)" }
        return plan.isSubscription ? "Subscribe for \(plan.price) a \(plan.period)" : "Unlock for \(plan.price)"
    }

    private var footer: some View {
        VStack(spacing: 14) {
            if let plan = selected {
                Text(terms(for: plan))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 18) {
                Button("Restore purchases") {
                    Task {
                        await store.restore()
                        if store.errorMessage != nil { showError = true }
                    }
                }
                NavigationLink("Terms") { LegalDocumentView(document: .terms) }
                NavigationLink("Privacy") { LegalDocumentView(document: .privacy) }
            }
            .font(.footnote.weight(.medium))
        }
    }

    private func terms(for plan: PlusStore.Plan) -> String {
        guard plan.isSubscription else { return "One payment of \(plan.price). No subscription." }
        let start = plan.trial.map { "After the \($0), " } ?? ""
        return "\(start)\(plan.price) a \(plan.period), charged to your Apple Account. It renews automatically "
            + "unless you cancel at least 24 hours before the end of the \(plan.period) in Settings › Apple Account › Subscriptions."
    }
}

/// Shown in place of a Plus feature for free users.
struct PlusUpsellCard: View {
    let feature: PlusFeature
    @State private var showPaywall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: feature.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Label("Pebble Plus", systemImage: "lock.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.accent)
                    Text(feature.title).font(.headline)
                }
            }
            Text(feature.detail).font(.subheadline).foregroundStyle(.secondary)
            Button { showPaywall = true } label: {
                Text("Unlock with Pebble Plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .sheet(isPresented: $showPaywall) { PaywallView(highlight: feature) }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
