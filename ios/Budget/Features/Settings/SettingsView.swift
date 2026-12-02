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
    @State private var showDeleteAccount = false
    @State private var confirmSignOut = false
    @State private var errorMessage: String?

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                accountSection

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
                    ThemeColorPicker()
                    NavigationLink { NotificationSettingsView() } label: {
                        Label("Alerts & reminders", systemImage: "bell.badge.fill")
                    }
                    Picker(selection: $settings.currencyCode) {
                        ForEach(currencyOptions, id: \.self) { code in
                            Text("\(code) (\(CurrencyInfo.symbol(for: code)))").tag(code)
                        }
                    } label: {
                        Label("Currency", systemImage: "dollarsign.circle")
                    }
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
            .sheet(isPresented: $showDeleteAccount) { DeleteAccountView() }
            .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { Task { await auth.signOut() } }
                Button("Sign Out of All Devices", role: .destructive) {
                    Task {
                        do { try await auth.signOutEverywhere() } catch { errorMessage = error.localizedDescription }
                    }
                }
            } message: {
                Text("Your data stays on this iPhone, but changes stop saving to your account until you sign in again.")
            }
            .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .task { await auth.refreshProfile() }
        }
    }

    private var currencyOptions: [String] {
        CurrencyInfo.common.contains(settings.currencyCode) ? CurrencyInfo.common : [settings.currencyCode] + CurrencyInfo.common
    }

    @ViewBuilder
    private var accountSection: some View {
        Section {
            if auth.isSignedIn {
                LabeledContent {
                    Text(auth.profile?.email ?? "Signed in").foregroundStyle(.secondary)
                } label: {
                    Label("Account", systemImage: "person.crop.circle.fill")
                }
                SyncStatusRow()
                NavigationLink { TwoFactorView() } label: {
                    LabeledContent {
                        Text(auth.profile?.mfaEnabled == true ? "On" : "Off")
                    } label: {
                        Label("Two-factor authentication", systemImage: "lock.shield.fill")
                    }
                }
                Button("Sign Out") { confirmSignOut = true }
                Button("Delete Account", role: .destructive) { showDeleteAccount = true }
            } else if auth.isBackendConfigured {
                SignInPromptCard { showSignIn = true }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        } header: {
            Text("Account")
        } footer: {
            if auth.isSignedIn {
                Text("Your data saves to your account automatically, encrypted. Sign in on another device to use it there.")
            } else if auth.isBackendConfigured {
                Text("Without an account, your data is only on this iPhone and can't be recovered if it's lost.")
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
                Text("Alerts you to several purchases in quick succession. This is a helpful nudge, not fraud protection; always contact your bank about charges you don't recognize.")
            }

            Section {
                Toggle("Bill & subscription reminders", isOn: $settings.billRemindersEnabled)
            } footer: {
                Text("Choose how far ahead to be reminded on each bill.")
            }

            Section {
                Toggle("Money taken out automatically", isOn: $settings.deductionAlertsEnabled)
            } footer: {
                Text("Get a notification whenever Pebble takes money out of an account by itself, like an autopay bill on its due date, with the amount and the new balance.")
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
                    Button {
                        withAnimation(.snappy) { settings.accentTheme = theme }
                    } label: {
                        ZStack {
                            Circle().fill(theme.color).frame(width: 32, height: 32)
                            if selected {
                                Circle().strokeBorder(theme.color, lineWidth: 2).frame(width: 42, height: 42)
                                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Shown to signed-out users: why an account is worth it, and a button to make one.
struct SignInPromptCard: View {
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "icloud.and.arrow.up.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Save your data").font(.headline)
                        Text("Recommended")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .foregroundStyle(Theme.accent)
                            .background(Theme.accent.opacity(0.14), in: Capsule())
                    }
                    Text("Sign in to keep your budgets, transactions and goals safe and use them on your other devices.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Button(action: action) {
                Text("Sign in or create an account").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .glowPanel(Theme.accent, padding: 16)
    }
}

/// When the account last saved, with a button to save now.
struct SyncStatusRow: View {
    private var sync: CloudSync { CloudSync.shared }

    var body: some View {
        HStack(spacing: 12) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved to your account")
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(isProblem ? Theme.warning : .secondary)
                }
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(isProblem ? Theme.warning : Theme.positive)
            }
            Spacer()
            if sync.status == .syncing {
                ProgressView()
            } else {
                Button("Save now") { Task { await sync.sync() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private var isProblem: Bool {
        switch sync.status {
        case .offline, .failed: true
        default: false
        }
    }

    private var symbol: String {
        isProblem ? "exclamationmark.icloud.fill" : "checkmark.icloud.fill"
    }

    private var detail: String {
        switch sync.status {
        case .syncing: return "Saving…"
        case .offline: return "Can't reach the server. Changes will save when you're back online."
        case .failed(let message): return message
        default:
            guard let date = sync.lastSavedAt else { return "Not saved yet" }
            return "Last saved \(date.formatted(.relative(presentation: .named)))"
        }
    }
}
