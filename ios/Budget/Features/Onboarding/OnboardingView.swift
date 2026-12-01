import SwiftData
import SwiftUI

struct OnboardingView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @State private var page = 0
    @State private var agreed = false
    @State private var enableLock = false
    @State private var shownDocument: LegalDocument?
    /// New users answer a few questions after accepting the terms.
    @State private var showSetup = false

    /// Existing users only need to accept updated terms.
    private var isReconsent: Bool { settings.hasCompletedOnboarding }
    private var lastPage: Int { isReconsent ? 0 : 3 }

    var body: some View {
        if showSetup {
            PersonalSetupView { finish(withSampleData: false) }
                .transition(.move(edge: .trailing))
        } else {
            introPages
        }
    }

    private var introPages: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                if isReconsent {
                    legalPage.tag(0)
                } else {
                    welcomePage.tag(0)
                    featuresPage.tag(1)
                    securityPage.tag(2)
                    legalPage.tag(3)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: isReconsent ? .never : .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            VStack(spacing: 12) {
                if page < lastPage {
                    Button {
                        withAnimation { page += 1 }
                    } label: {
                        Text("Continue").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        if isReconsent { finish(withSampleData: false) } else { withAnimation(.snappy) { showSetup = true } }
                    } label: {
                        Text(isReconsent ? "Accept and Continue" : "Get Started").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!agreed)

                    if !isReconsent {
                        Button("Explore with sample data") { finish(withSampleData: true) }
                            .disabled(!agreed)
                    }
                }
            }
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(item: $shownDocument) { document in
            NavigationStack {
                LegalDocumentView(document: document)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { shownDocument = nil } } }
            }
        }
    }

    // MARK: Pages

    private var welcomePage: some View {
        VStack(spacing: 20) {
            Spacer()
            PebbleMark(size: 110)
            VStack(spacing: 6) {
                Text(Brand.title)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(Brand.slogan)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            Text("Track every dollar, stay on budget and save for what matters. Small steps add up.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 28)
    }

    private var featuresPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Everything you need")
                    .font(.largeTitle.bold())
                    .padding(.top, 48)
                FeatureRow(symbol: "plus.circle.fill", color: .blue, title: "Quick to track",
                           text: "Log an expense in seconds and see every account's balance in one place.")
                FeatureRow(symbol: "chart.pie.fill", color: .orange, title: "Budgets that make sense",
                           text: "Monthly limits per category with clear charts showing what's left.")
                FeatureRow(symbol: "bell.badge.fill", color: .red, title: "Smart alerts",
                           text: "Get a heads-up before you overspend, when bills are due, or when spending looks unusual.")
                FeatureRow(symbol: "target", color: .green, title: "Savings goals",
                           text: "Build an emergency fund or save for a trip and watch your progress grow.")
            }
            .padding(.horizontal, 28)
        }
    }

    private var securityPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Private by design")
                    .font(.largeTitle.bold())
                    .padding(.top, 48)
                FeatureRow(symbol: "iphone", color: .teal, title: "Your data stays on your iPhone",
                           text: "Budgets and transactions are stored on this device, not on our servers.")
                FeatureRow(symbol: "eye.slash.fill", color: .indigo, title: "No bank logins",
                           text: "Pebble never asks for your bank password and never connects to your bank.")
                FeatureRow(symbol: "lock.shield.fill", color: .purple, title: "Locked down",
                           text: "Lock the app with Face ID, hide amounts when others are around, and no ads or tracking. Ever.")
                if BiometricAuthenticator.isAvailable {
                    Toggle(isOn: $enableLock) {
                        Label("Lock with \(BiometricAuthenticator.label)", systemImage: BiometricAuthenticator.symbol)
                            .font(.headline)
                    }
                    .card()
                }
            }
            .padding(.horizontal, 28)
        }
    }

    private var legalPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(isReconsent ? "We've updated our terms" : "Before you start")
                    .font(.largeTitle.bold())
                    .padding(.top, 48)
                Label {
                    Text("Pebble is a budgeting tool, **not financial advice**. Balances are only as accurate as what you enter, and alerts are best-effort. Always confirm with your bank's official statements.")
                } icon: {
                    Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
                .card()

                VStack(spacing: 0) {
                    ForEach([LegalDocument.terms, .privacy, .disclaimer]) { document in
                        Button { shownDocument = document } label: {
                            HStack {
                                Label(document.title, systemImage: document.symbol)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if document != .disclaimer { Divider() }
                    }
                }
                .card(padding: 14)

                Toggle(isOn: $agreed) {
                    Text("I'm 18 or older and agree to the Terms of Service and Privacy Policy, and I've read the Financial Disclaimer.")
                        .font(.callout)
                }
                .toggleStyle(CheckboxToggleStyle())
            }
            .padding(.horizontal, 28)
        }
    }

    // MARK: Actions

    private func finish(withSampleData: Bool) {
        guard agreed else { return }
        if withSampleData { SampleData.load(into: context, currency: settings.currencyCode) }
        let wasReconsent = isReconsent
        Task {
            if enableLock, await BiometricAuthenticator.authenticate(reason: "Confirm to turn on App Lock.") {
                settings.appLockEnabled = true
            }
            settings.acceptedLegalVersion = LegalDocument.currentVersion
            settings.hasCompletedOnboarding = true
            // Ask only if the setup questions were skipped (they ask themselves) and some alerts are on.
            let anyAlerts = settings.budgetAlertsEnabled || settings.billRemindersEnabled
                || settings.deductionAlertsEnabled || settings.rapidPurchaseAlertsEnabled
            if !wasReconsent, anyAlerts, await NotificationManager.shared.authorizationStatus() == .notDetermined {
                await NotificationManager.shared.requestAuthorization()
            }
        }
    }
}

private struct FeatureRow: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(color.gradient)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}

struct CheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.title2)
                    .foregroundStyle(configuration.isOn ? Theme.accent : .secondary)
                configuration.label
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? [.isSelected] : [])
    }
}
