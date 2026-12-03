import SwiftData
import SwiftUI

/// Sets up automatic Apple Pay logging with a ready-made shortcut (add it, switch it on),
/// and lets the user choose which cards are recorded and which account each one goes to.
struct ApplePayGuideView: View {
    /// The shared iCloud link to Pebble's ready-made shortcut.
    static let shortcutLink = URL(string: "https://www.icloud.com/shortcuts/7669184ef60843b2822e219d24b04e94")

    /// The ready-made shortcut carries its own Wallet trigger, which needs iOS 27. On iOS 26
    /// the trigger is dropped when it's added, so the amount and shop come through empty.
    /// Those users either build the automation themselves or update iOS.
    static var supportsReadyMadeShortcut: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-PebbleSimulateIOS26") { return false }
        #endif
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }

    enum OlderIOSChoice: String, CaseIterable, Identifiable {
        case manual = "Set it up myself"
        case update = "Update to iOS 27"
        var id: Self { self }
    }

    @Environment(\.openURL) private var openURL
    @Environment(AppSettings.self) private var settings
    @Environment(PlusStore.self) private var plus
    @Query(sort: \Account.name) private var accounts: [Account]
    @State private var olderIOSChoice: OlderIOSChoice = .manual

    /// iOS 26: build the Wallet automation by hand in Shortcuts.
    private let manualSteps: [(String, String)] = [
        ("Start a new automation", "Open Shortcuts, tap the **Automation** tab, then the **+** button."),
        ("Choose Transaction", "Scroll down and tap **Transaction**. Leave every card and category ticked, choose **Run Immediately** and turn off **Notify When Run**. Tap **Next**."),
        ("Add Pebble's action", "Tap **New Blank Automation**, then **Add Action**. Search for **Pebble** and tap **Log Apple Pay Purchase**."),
        ("Fill in the amount", "Tap **Amount** and choose **Shortcut Input**. Then tap the blue **Shortcut Input** and change it to **Amount**."),
        ("Fill in the shop and card", "Do the same for **Merchant** (pick **Merchant**) and **Card** (pick **Card or Pass**). Tap **Done**. You're set."),
    ]

    /// iOS 26: or update, then use the one-tap shortcut.
    private let updateSteps: [(String, String)] = [
        ("Update your iPhone", "Open the **Settings** app, then **General › Software Update**, and install iOS 27."),
        ("Come back to Pebble", "Open this screen again. The one-tap shortcut appears here once you're on iOS 27."),
    ]

    private let steps: [(String, String)] = [
        ("Add the shortcut", "Tap the button below, then **Add Shortcut**."),
        ("Switch it on", "Open the new **Pebble: Apple Pay** shortcut and turn on the switch at the top."),
        ("Keep it to one alert", "In Shortcuts, open the **Automation** tab, tap the Pebble automation and turn off **Notify When Run**. Then you only get Pebble's notification, not one from Shortcuts too."),
    ]

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "wave.3.right.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.accent)
                    Text("Every time you tap your iPhone or Apple Watch to pay in a shop, Pebble adds the purchase for you, with the amount, the shop and a category.")
                        .font(.subheadline)
                }
                .padding(.vertical, 6)
            }

            if plus.isPlus {
                Section {
                    Toggle(isOn: $settings.applePayEnabled) {
                        Label("Auto-add purchases", systemImage: "wave.3.right")
                    }
                    if !settings.applePayEnabled, let url = URL(string: "shortcuts://") {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Remove the shortcut", systemImage: "trash")
                        }
                    }
                } footer: {
                    if settings.applePayEnabled {
                        Text("Turn this off any time to stop Pebble adding Apple Pay purchases.")
                    } else {
                        Text("Pebble now ignores Apple Pay purchases. To remove the shortcut completely, open Shortcuts, press and hold **Pebble: Apple Pay** and tap **Delete**.")
                    }
                }

                if Self.supportsReadyMadeShortcut {
                    Section("Set up in a few seconds") {
                        stepRows(steps, openShortcutsAt: steps.count - 1)
                    }

                    Section {
                        Button {
                            if let url = Self.shortcutLink { openURL(url) }
                        } label: {
                            Label("Add to Shortcuts", systemImage: "plus.app.fill")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(Self.shortcutLink == nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("It works with every card in your Wallet. Choose which cards to record, and their accounts, below.")
                    }
                } else {
                    Section {
                        Label {
                            Text("The one-tap shortcut needs iOS 27, and this iPhone is on an older version. Choose how you'd like to set it up.")
                        } icon: {
                            Image(systemName: "info.circle.fill").foregroundStyle(Theme.accent)
                        }
                        .font(.subheadline)
                        Picker("How to set up", selection: $olderIOSChoice.animation()) {
                            ForEach(OlderIOSChoice.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .id(settings.accentTheme)
                    }

                    switch olderIOSChoice {
                    case .manual:
                        Section {
                            stepRows(manualSteps, openShortcutsAt: 0)
                        } header: {
                            Text("Set it up yourself, about a minute")
                        } footer: {
                            Text("It works with every card in your Wallet. Choose which cards to record, and their accounts, below.")
                        }
                    case .update:
                        Section {
                            stepRows(updateSteps, openShortcutsAt: nil)
                        } header: {
                            Text("Update, then set up in one tap")
                        } footer: {
                            Text("Updating is free and keeps everything in Pebble. Back up your iPhone first if you can.")
                        }
                    }
                }

                Section {
                    if let run = settings.applePayLastRun {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(run.message)
                                Text(run.date.formatted(.relative(presentation: .named)).capitalized)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: run.added ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(run.added ? Theme.positive : Theme.warning)
                        }
                        .font(.subheadline)
                    } else {
                        Label("Nothing has reached Pebble yet. Pay with Apple Pay in a shop and the result shows here.",
                              systemImage: "hourglass")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Last Apple Pay purchase")
                } footer: {
                    Text("Still empty after paying? The shortcut didn't run. Check the tips under Good to know.")
                }

                Section {
                    if settings.walletCards.isEmpty {
                        Text("Pay with Apple Pay once and the card shows up here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach($settings.walletCards) { $card in
                        WalletCardRow(card: $card, accounts: accounts)
                    }
                    .onDelete { settings.walletCards.remove(atOffsets: $0) }
                } header: {
                    Text("Your cards")
                } footer: {
                    if !settings.walletCards.isEmpty {
                        Text("Turn a card off and Pebble ignores its payments. **Best match** picks the account by the card's name or last digits, or uses your main account.")
                    }
                }
            } else {
                Section {
                    PlusUpsellCard(feature: .applePay)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                Label("Pebble learns your categories. Change one once and that shop's next purchase follows.", systemImage: "sparkles")
                Label("Only in-store taps are caught. Apple Pay inside other apps or on websites, like a ride in a taxi app, doesn't reach Shortcuts, so add those yourself with the + button.", systemImage: "info.circle")
                Label("Transfers, cash and income also need adding yourself.", systemImage: "banknote")
                Label("Nothing added after tapping in a shop? Check the shortcut's switch is on, Wallet can send notifications (Settings › Notifications › Wallet) and Wallet can use mobile data. Some banks send the payment to Wallet late, which can make it miss.", systemImage: "bell.badge")
                Label("The first time it runs, Shortcuts may ask if the shortcut can use Pebble. Tap **Allow** (or **Always Allow**), otherwise Shortcuts blocks it and nothing reaches Pebble.", systemImage: "hand.raised")
                Label("Shortcuts says the action isn't allowed or Pebble can't be found? Open Pebble once, then pay again. If it still fails, delete the shortcut or automation and set it up again.", systemImage: "arrow.clockwise")
            } header: {
                Text("Good to know")
            }
            .font(.subheadline)

            Section {
                Label("No bank login, no server. Payment details go straight from Wallet to Pebble on this iPhone.", systemImage: "lock.shield")
                    .font(.subheadline)
            } footer: {
                Text("To stop, turn the shortcut's switch off or delete it in the Shortcuts app.")
            }
        }
        .themedListBackground()
        .navigationTitle("Auto-add Apple Pay")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Numbered steps. `openShortcutsAt` adds an "Open Shortcuts" button under that step.
    @ViewBuilder
    private func stepRows(_ list: [(String, String)], openShortcutsAt: Int?) -> some View {
        ForEach(Array(list.enumerated()), id: \.offset) { index, step in
            HStack(alignment: .top, spacing: 12) {
                Text("\(index + 1)")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Theme.accent, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(step.0).font(.body.weight(.semibold))
                    Text(.init(step.1)).font(.subheadline).foregroundStyle(.secondary)
                    if index == openShortcutsAt, let url = URL(string: "shortcuts://") {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .padding(.top, 4)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// One Wallet card: record it or not, and which account its payments go to.
private struct WalletCardRow: View {
    @Binding var card: WalletCard
    let accounts: [Account]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $card.isTracked.animation()) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.name)
                    Text(card.isTracked ? "Last used \(card.lastUsed.formatted(.relative(presentation: .named)))" : "Not recorded")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if card.isTracked, !accounts.isEmpty {
                Picker("Account", selection: $card.accountID) {
                    Text("Best match").tag(UUID?.none)
                    ForEach(accounts) { account in
                        Text(account.displayName).tag(Optional(account.id))
                    }
                }
                .font(.subheadline)
            }
        }
        .padding(.vertical, 2)
    }
}
