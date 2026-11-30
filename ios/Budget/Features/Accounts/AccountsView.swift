import SwiftData
import SwiftUI

struct AccountsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AuthService.self) private var auth
    @Environment(BankSyncService.self) private var bankSync
    @Environment(AppSettings.self) private var settings
    @Query(sort: \Account.name) private var accounts: [Account]
    @State private var showSignIn = false
    @State private var showAddManual = false
    @State private var editing: Account?
    @State private var disconnecting: LinkedItem?
    @State private var errorMessage: String?

    private var manual: [Account] { accounts.filter { !$0.isLinked } }
    private var assets: Decimal { accounts.filter { !$0.kind.isLiability }.reduce(0) { $0 + $1.balance } }
    private var debts: Decimal { accounts.filter { $0.kind.isLiability }.reduce(0) { $0 + $1.balance } }

    /// Linked accounts whose connection the server no longer reports (e.g. after signing out).
    private var orphaned: [Account] {
        let known = Set(bankSync.items.map(\.itemId))
        return accounts.filter { $0.isLinked && !known.contains($0.plaidItemId ?? "") }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Assets") { MoneyText(amount: assets) }
                LabeledContent("Debts") { MoneyText(amount: debts) }
                LabeledContent("Net worth") { MoneyText(amount: assets - debts).fontWeight(.bold) }
            }

            connectSection

            ForEach(bankSync.items) { item in
                Section {
                    ForEach(accounts.filter { $0.plaidItemId == item.itemId }) { account in
                        Button { editing = account } label: { AccountRow(account: account) }.buttonStyle(.plain)
                    }
                    if item.needsReconnect {
                        Button {
                            link(reconnecting: item.itemId)
                        } label: {
                            Label("Reconnect — your bank needs you to sign in again", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                                .foregroundStyle(Theme.warning)
                        }
                    }
                    Button("Disconnect \(item.institutionName ?? "bank")", role: .destructive) { disconnecting = item }
                } header: {
                    Text(item.institutionName ?? "Connected bank")
                }
            }

            if !orphaned.isEmpty {
                Section {
                    ForEach(orphaned) { account in
                        Button { editing = account } label: { AccountRow(account: account) }.buttonStyle(.plain)
                    }
                } header: {
                    Text("Not updating")
                } footer: {
                    Text(auth.isSignedIn ? "These accounts are no longer connected." : "Sign in to keep these accounts up to date.")
                }
            }

            Section {
                ForEach(manual) { account in
                    Button { editing = account } label: { AccountRow(account: account) }.buttonStyle(.plain)
                }
                Button { showAddManual = true } label: { Label("Add cash, wallet or other account", systemImage: "plus") }
            } header: {
                Text("Manual accounts")
            } footer: {
                Text("Track cash, e-wallets or anything you can't connect. You update these balances yourself.")
            }
        }
        .navigationTitle("Accounts")
        .refreshable { await bankSync.sync(context: context) }
        .toolbar {
            if auth.isSignedIn {
                Button { Task { await bankSync.sync(context: context) } } label: {
                    if bankSync.isSyncing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(bankSync.isSyncing)
                .accessibilityLabel("Sync now")
            }
        }
        .task { await bankSync.refreshItems() }
        .sheet(isPresented: $showSignIn) { SignInView() }
        .sheet(isPresented: $showAddManual) { AccountEditorView(account: nil) }
        .sheet(item: $editing) { AccountEditorView(account: $0) }
        .confirmationDialog("Disconnect \(disconnecting?.institutionName ?? "this bank")?",
                            isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
                            titleVisibility: .visible) {
            Button("Disconnect and remove its data", role: .destructive) {
                guard let item = disconnecting else { return }
                Task {
                    do { try await bankSync.unlink(itemId: item.itemId, context: context) } catch { errorMessage = error.localizedDescription }
                }
            }
        } message: {
            Text("Access is revoked at Plaid and this bank's accounts and imported transactions are removed from this iPhone.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var connectSection: some View {
        Section {
            if !auth.isBackendConfigured {
                Label("Bank sync isn't configured in this build.", systemImage: "wrench.and.screwdriver")
                    .foregroundStyle(.secondary)
            } else if !auth.isSignedIn {
                Button { showSignIn = true } label: {
                    Label("Sign in to connect banks, cards & e-wallets", systemImage: "person.crop.circle.badge.plus")
                }
            } else {
                Button { link(reconnecting: nil) } label: {
                    HStack {
                        Label("Connect a bank, card or e-wallet", systemImage: "link.badge.plus")
                        if bankSync.isLinking { Spacer(); ProgressView() }
                    }
                }
                .disabled(bankSync.isLinking || !PlaidLinkFlow.isAvailable)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Read-only connection powered by Plaid. Your bank login goes directly to Plaid; we never see it, and the app can't move money.")
                if let last = bankSync.lastSyncedAt {
                    Text("Last updated \(last.formatted(.relative(presentation: .named))).")
                }
                if let error = bankSync.lastError { Text(error).foregroundStyle(Theme.negative) }
            }
        }
    }

    private func link(reconnecting itemId: String?) {
        Task {
            do {
                try await bankSync.linkBank(context: context, reconnecting: itemId)
            } catch PlaidLinkError.cancelled {
                // User closed Plaid Link; nothing to report.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct AccountRow: View {
    let account: Account

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(symbol: account.kind.symbol, colorHex: account.kind.isLiability ? "#FF453A" : "#118896")
            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName).font(.body.weight(.medium)).lineLimit(1)
                Text([account.institution, account.kind.label].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                MoneyText(amount: account.balance).font(.body.weight(.semibold))
                if account.kind.isLiability { Text("owed").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct AccountEditorView: View {
    let account: Account?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @State private var name = ""
    @State private var kind: AccountKind = .cash
    @State private var institution = ""
    @State private var balance: Decimal = 0
    @State private var confirmDelete = false

    private var isLinked: Bool { account?.isLinked ?? false }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Account name", text: $name).textInputAutocapitalization(.words)
                    if isLinked {
                        LabeledContent("Type", value: kind.label)
                        LabeledContent("Institution", value: institution)
                        LabeledContent("Balance") { MoneyText(amount: balance) }
                    } else {
                        Picker("Type", selection: $kind) {
                            ForEach(AccountKind.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                        }
                        TextField("Institution (optional)", text: $institution)
                        LabeledContent(kind.isLiability ? "Amount owed" : "Balance") {
                            CurrencyField(title: "0", value: $balance, currencyCode: settings.currencyCode)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                } footer: {
                    if isLinked, let synced = account?.lastSynced {
                        Text("Balance from your bank, updated \(synced.formatted(.relative(presentation: .named))).")
                    }
                }
                if account != nil && !isLinked {
                    Section {
                        Button("Delete Account", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Transactions assigned to this account will also be deleted.")
                    }
                }
            }
            .navigationTitle(account == nil ? "New Account" : "Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(trimmedName.isEmpty || trimmedName.count > 60)
                }
            }
            .onAppear {
                guard let account else { return }
                name = account.name
                kind = account.kind
                institution = account.institution ?? ""
                balance = account.balance
            }
            .confirmationDialog("Delete this account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let account { context.delete(account) }
                    try? context.save()
                    dismiss()
                }
            }
        }
    }

    private func save() {
        let target: Account
        if let account {
            target = account
        } else {
            target = Account(name: trimmedName, kind: kind, currencyCode: settings.currencyCode)
            context.insert(target)
        }
        target.name = trimmedName
        if !target.isLinked {
            target.kind = kind
            target.institution = institution.trimmingCharacters(in: .whitespaces).isEmpty ? nil : institution
            target.balance = balance
        }
        try? context.save()
        dismiss()
    }
}
