import SwiftData
import SwiftUI

struct OnboardingView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @Environment(AuthService.self) private var auth
    @State private var page = 0
    @State private var showSignIn = false
    @State private var agreed = false
    @State private var enableLock = false
    @State private var shownDocument: LegalDocument?

    /// Existing users only need to accept updated terms.
    private var isReconsent: Bool { settings.hasCompletedOnboarding }
    /// The last page offers an account, when this build can reach the server.
    private var offersAccount: Bool { auth.isBackendConfigured && !auth.isSignedIn }
    private var legalPageIndex: Int { isReconsent ? 0 : 3 }
    private var lastPage: Int { isReconsent ? 0 : (offersAccount ? 4 : 3) }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                if isReconsent {
                    legalPage.tag(0)
                } else {
                    welcomePage.tag(0)
                    featuresPage.tag(1)
                    securityPage.tag(2)
                    legalPage.tag(3)
                    if offersAccount { accountPage.tag(4) }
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
                    .disabled(page == legalPageIndex && !agreed)
                } else if page == 4 {
                    Button {
                        showSignIn = true
                    } label: {
                        Label("Sign in or create an account", systemImage: "person.crop.circle.badge.checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Continue without an account") { finish(withSampleData: false) }
                    Button("Explore with sample data") { finish(withSampleData: true) }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        finish(withSampleData: false)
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
        .onChange(of: page) { _, newPage in
            // The terms must be accepted before moving past them.
            if newPage > legalPageIndex && !agreed { withAnimation { page = legalPageIndex } }
        }
        .onChange(of: auth.isSignedIn) { _, signedIn in
            // Signed in from the account page: their saved data comes down automatically.
            if signedIn && agreed && !settings.hasCompletedOnboarding { finish(withSampleData: false) }
        }
        .sheet(isPresented: $showSignIn) { SignInView() }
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
                Text(Brand.name)
                    .font(.system(size: 44, weight: .bold, design: .rounded))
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
                FeatureRow(symbol: "icloud.and.arrow.up.fill", color: .teal, title: "Saved to your account",
                           text: "Sign in and your data is saved to your account, encrypted, so it's there on your other devices. Prefer not to? It stays on this iPhone.")
                FeatureRow(symbol: "eye.slash.fill", color: .indigo, title: "No bank logins",
                           text: "Pebble never asks for your bank password and never connects to your bank.")
                FeatureRow(symbol: "lock.shield.fill", color: .purple, title: "Locked down",
                           text: "Encrypted connections, optional two-factor sign-in, and no ads or tracking. Ever.")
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

    private var accountPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Recommended")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .foregroundStyle(Theme.accent)
                        .background(Theme.accent.opacity(0.14), in: Capsule())
                    Text("Keep your data safe")
                        .font(.largeTitle.bold())
                }
                .padding(.top, 48)
                FeatureRow(symbol: "arrow.triangle.2.circlepath", color: .blue, title: "Use it on all your devices",
                           text: "Sign in on a new iPhone or iPad and your budgets, transactions and goals are there.")
                FeatureRow(symbol: "lifepreserver.fill", color: .orange, title: "Never lose your progress",
                           text: "Lose or replace your phone and nothing is lost. Changes save automatically.")
                FeatureRow(symbol: "lock.shield.fill", color: .purple, title: "Encrypted and private",
                           text: "Your data is encrypted on our server and never sold or shared. Delete it any time.")
                Text("Use your email or Google. You can also sign in later from settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
            CloudSync.shared.scheduleSync(after: 0)
            if !wasReconsent { await NotificationManager.shared.requestAuthorization() }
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
