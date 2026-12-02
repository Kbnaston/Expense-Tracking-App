import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    /// Shown as the "You" tab rather than a sheet.
    var isTab = false
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(AuthService.self) private var auth
    @State private var showSignIn = false
    @State private var showSetup = false
    @State private var showDeleteAccount = false
    @State private var confirmSignOut = false
    @State private var errorMessage: String?

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                accountSection

                PlusSettingsSection()

                Section {
                    if BiometricAuthenticator.isAvailable {
                        Toggle(isOn: Binding(get: { settings.appLockEnabled }, set: setAppLock)) {
                            Label("Lock with \(BiometricAuthenticator.label)", systemImage: BiometricAuthenticator.symbol)
                        }
                        if settings.appLockEnabled {
                            Picker("Require unlock", selection: $settings.lockGracePeriod) {
                                Text("Immediately").tag(0)
                                Text("After 1 minute").tag(60)
                                Text("After 5 minutes").tag(300)
                                Text("After 15 minutes").tag(900)
                            }
                        }
                    } else {
                        Label("Set a device passcode to enable App Lock.", systemImage: "lock.slash")
                            .foregroundStyle(.secondary)
                    }
                    Toggle(isOn: $settings.privacyShieldEnabled) {
                        Label("Hide in app switcher", systemImage: "rectangle.on.rectangle.slash")
                    }
                    Toggle(isOn: $settings.hideAmounts) {
                        Label("Hide amounts", systemImage: "eye.slash")
                    }
                } header: {
                    Text("Privacy & security")
                } footer: {
                    Text("Hide amounts shows •••• instead of numbers, including in notifications, for when people are looking over your shoulder.")
                }

                Section {
                    Picker(selection: $settings.appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    // Menu pickers keep the colour they were drawn with; rebuild them when the colour changes.
                    .id(settings.accentTheme)
                    ThemeColorPicker()
                    NavigationLink { NotificationSettingsView() } label: {
                        Label("Alerts & reminders", systemImage: "bell.badge.fill")
                    }
                    NavigationLink { ApplePayGuideView() } label: {
                        Label("Auto-add Apple Pay", systemImage: "wave.3.right")
                    }
                    Picker(selection: $settings.currencyCode) {
                        ForEach(currencyOptions, id: \.self) { code in
                            Text("\(code) (\(CurrencyInfo.symbol(for: code)))").tag(code)
                        }
                    } label: {
                        Label("Currency", systemImage: "dollarsign.circle")
                    }
                    .id(settings.accentTheme)
                    NavigationLink { DataSettingsView() } label: {
                        Label("Export & data", systemImage: "square.and.arrow.up.on.square")
                    }
                } header: {
                    Text("Preferences")
                }

                Section {
                    NavigationLink { HelpView() } label: {
                        Label("Help & FAQ", systemImage: "questionmark.circle.fill")
                    }
                } header: {
                    Text("Help")
                }

                LegalLinksSection()

                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Brand.name).font(.body.weight(.semibold))
                            Text(Brand.slogan).font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        PebbleMark(size: 28)
                    }
                    LabeledContent("Version", value: AppInfo.version)
                    if let url = URL(string: "mailto:\(AppInfo.supportEmail)") {
                        Link(destination: url) { Label("Contact support", systemImage: "envelope") }
                    }
                } header: {
                    Text("About")
                } footer: {
                    Text("Pebble is not a bank and does not provide financial advice.")
                }
            }
            .themedListBackground()
            .navigationTitle(isTab ? "You" : "Settings")
            .navigationBarTitleDisplayMode(isTab ? .large : .inline)
            .toolbar {
                if !isTab {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .sheet(isPresented: $showSignIn) { SignInView() }
            .sheet(isPresented: $showSetup) { PersonalSetupView(isEditing: true) { showSetup = false } }
            .sheet(isPresented: $showDeleteAccount) { DeleteAccountView() }
            .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { Task { await auth.signOut() } }
                Button("Sign Out of All Devices", role: .destructive) {
                    Task {
                        do { try await auth.signOutEverywhere() } catch { errorMessage = error.localizedDescription }
                    }
                }
            } message: {
                Text("Your data on this iPhone stays. Connected accounts stop updating until you sign in again.")
            }
            .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .task { await auth.refreshProfile() }
        }
        // Settings is usually a sheet: give it the chosen colour directly so it changes as soon as a new one is picked.
        .tint(Theme.accent)
    }

    private var currencyOptions: [String] {
        CurrencyInfo.common.contains(settings.currencyCode) ? CurrencyInfo.common : [settings.currencyCode] + CurrencyInfo.common
    }

    @ViewBuilder
    private var accountSection: some View {
        Section {
            Button { showSetup = true } label: {
                HStack(spacing: 12) {
                    ProfileBadge(size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.userName.isEmpty ? "Tell Pebble about you" : settings.userName)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("Name, pay, fixed costs and goals")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } header: {
            Text("You")
        } footer: {
            Text("Answer the setup questions again and Pebble updates your budgets to match.")
        }

        if AuthService.accountsEnabled {
            onlineAccountSection
        } else {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stored on this iPhone")
                        Text("No account or sign-in needed. Everything you add stays on this device.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "iphone").foregroundStyle(Theme.accent)
                }
            } header: {
                Text("Your data")
            } footer: {
                Text("To keep a copy somewhere else, use Export & data below.")
            }
        }
    }

    @ViewBuilder
    private var onlineAccountSection: some View {
        Section {
            if auth.isSignedIn {
                LabeledContent {
                    Text(auth.profile?.email ?? "Signed in").foregroundStyle(.secondary)
                } label: {
                    Label("Account", systemImage: "person.crop.circle.fill")
                }
                NavigationLink { TwoFactorView() } label: {
                    LabeledContent {
                        Text(auth.profile?.mfaEnabled == true ? "On" : "Off")
                    } label: {
                        Label("Two-factor authentication", systemImage: "lock.shield.fill")
                    }
                }
                Button("Sign Out") { confirmSignOut = true }
                Button("Delete Account", role: .destructive) { showDeleteAccount = true }
            } else {
                if auth.isBackendConfigured {
                    Button { showSignIn = true } label: {
                        Label("Sign in or create an account", systemImage: "person.crop.circle.badge.plus")
                    }
                }
            }
        } header: {
            Text("Account")
        } footer: {
            if !auth.isSignedIn {
                Text("An account is optional. Everything works without one, and your budgets and transactions stay on this iPhone.")
            }
        }
    }

    private func setAppLock(_ enabled: Bool) {
        Task {
            // Prove the device owner is present before changing the lock in either direction.
            guard await BiometricAuthenticator.authenticate(reason: enabled ? "Turn on App Lock." : "Turn off App Lock.") else { return }
            settings.appLockEnabled = enabled
        }
    }
}

struct NotificationSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: UNAuthorizationStatus = .notDetermined

    var body: some View {
        @Bindable var settings = settings
        Form {
            if status == .denied {
                Section {
                    Label("Notifications are turned off for Pebble.", systemImage: "bell.slash.fill")
                        .foregroundStyle(Theme.warning)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open iPhone Settings", destination: url)
                    }
                }
            } else if status == .notDetermined {
                Section {
                    Button("Allow Notifications") {
                        Task {
                            await NotificationManager.shared.requestAuthorization()
                            await refreshStatus()
                        }
                    }
                }
            }

            Section {
                Toggle("Budget alerts", isOn: $settings.budgetAlertsEnabled)
                if settings.budgetAlertsEnabled {
                    VStack(alignment: .leading) {
                        Text("Warn me at \(Int(settings.budgetWarningThreshold * 100))% of a budget")
                        Slider(value: $settings.budgetWarningThreshold, in: 0.5...0.95, step: 0.05)
                    }
                }
            } footer: {
                Text("You'll also be alerted when a category goes over its limit.")
            }

            Section {
                Toggle("Unusual spending", isOn: $settings.rapidPurchaseAlertsEnabled)
            } footer: {
                Text("Alerts you when you log 3 or more purchases within 10 minutes, or 8 or more in one day. This is a helpful nudge, not fraud protection; always contact your bank about charges you don't recognize.")
            }

            Section {
                Toggle("Bill & subscription reminders", isOn: $settings.billRemindersEnabled)
            } footer: {
                Text("Choose how far ahead to be reminded on each bill.")
            }

            Section {
                Toggle("Money taken out automatically", isOn: $settings.deductionAlertsEnabled)
            } footer: {
                Text("Get a notification whenever Pebble takes money out of an account by itself, like an autopay bill on its due date or an Apple Pay purchase, with the amount and the new balance.")
            }
        }
        .navigationTitle("Alerts & Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshStatus() } }
        }
        .onChange(of: settings.billRemindersEnabled) { _, enabled in
            let bills = (try? context.fetch(FetchDescriptor<Bill>())) ?? []
            if enabled {
                NotificationManager.shared.rescheduleAll(bills)
            } else {
                bills.forEach { NotificationManager.shared.cancelReminder(for: $0.id) }
            }
        }
    }

    private func refreshStatus() async {
        status = await NotificationManager.shared.authorizationStatus()
    }
}

/// A row of colour swatches; the whole app switches as soon as one is tapped.
struct ThemeColorPicker: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PlusStore.self) private var plus
    @State private var showPaywall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Theme colour", systemImage: "paintpalette.fill")
                Spacer()
                Text(settings.accentTheme.name).foregroundStyle(.secondary)
            }
            // Two rows of six, so every colour has room for a 44-point tap target.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: 4) {
                ForEach(AccentTheme.allCases) { theme in
                    let selected = settings.accentTheme == theme
                    let locked = !PlusRules.canUse(theme, isPlus: plus.isPlus)
                    Button {
                        if locked { showPaywall = true } else { withAnimation(.snappy) { settings.accentTheme = theme } }
                    } label: {
                        ZStack {
                            Circle().fill(theme.color).frame(width: 32, height: 32)
                            if locked {
                                Image(systemName: "lock.fill").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            }
                            if selected {
                                Circle().strokeBorder(theme.color, lineWidth: 2).frame(width: 42, height: 42)
                                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(locked ? "\(theme.name), Pebble Plus" : theme.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showPaywall) { PaywallView(highlight: .themes) }
    }
}
