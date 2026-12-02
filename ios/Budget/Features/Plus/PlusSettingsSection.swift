import StoreKit
import SwiftUI

/// Settings › Pebble Plus: upgrade, or see that it's on and manage the subscription.
struct PlusSettingsSection: View {
    @Environment(PlusStore.self) private var plus
    @Environment(AppSettings.self) private var settings
    @State private var showPaywall = false
    @State private var showManage = false

    var body: some View {
        Section {
            if plus.isPlus {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pebble Plus").font(.body.weight(.semibold))
                        Text("Active. Thanks for supporting Pebble!").font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "star.circle.fill").foregroundStyle(Theme.accent)
                }
                if !settings.plusTestUnlocked {
                    Button { showManage = true } label: {
                        Label("Manage subscription", systemImage: "creditcard")
                    }
                }
                #if DEBUG
                if settings.plusTestUnlocked {
                    Button(role: .destructive) {
                        Task { await plus.resetTestPurchase() }
                    } label: {
                        Label("Undo test purchase", systemImage: "arrow.uturn.backward")
                    }
                }
                #endif
            } else {
                Button { showPaywall = true } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Get Pebble Plus").font(.body.weight(.semibold)).foregroundStyle(.primary)
                            Text("Apple Pay auto-add, savings coach, full insights and more.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "star.circle.fill").foregroundStyle(Theme.accent)
                    }
                }
                Button("Restore purchases") { Task { await plus.restore() } }
            }
        } header: {
            Text("Pebble Plus")
        } footer: {
            #if DEBUG
            if settings.plusTestUnlocked {
                Text("Test purchase on this debug build. No money was charged.")
            }
            #endif
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .manageSubscriptionsSheet(isPresented: $showManage)
    }
}
