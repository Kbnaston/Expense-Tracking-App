import SwiftData
import SwiftUI

struct AccountsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \Account.name) private var accounts: [Account]
    @State private var showAddAccount = false
    @State private var editing: Account?

    /// Money you have right now: bank, savings, e-wallet and cash accounts.
    private var cash: Decimal { accounts.filter(\.kind.isSpendable).reduce(0) { $0 + $1.balance } }
    private var assets: Decimal { accounts.filter { !$0.kind.isLiability }.reduce(0) { $0 + $1.balance } }
    private var debts: Decimal { accounts.filter { $0.kind.isLiability }.reduce(0) { $0 + $1.balance } }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Total balance").font(.subheadline).foregroundStyle(.secondary)
                    MoneyText(amount: cash).font(.system(size: 40, weight: .semibold, design: .rounded))
                        
                    HStack(spacing: 16) {
                        Text("Owed \(settings.format(debts))")
                        Text("Net worth \(settings.format(assets - debts))")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .heroPanel(Theme.accent, shadow: false)
                .accessibilityElement(children: .combine)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
            }
            Section {
                NavigationLink { TransactionsView() } label: {
                    Label("All transactions", systemImage: "list.bullet")
                }
            }

            Section {
                ForEach(accounts) { account in accountLink(account) }
                Button { showAddAccount = true } label: { Label("Add an account", systemImage: "plus") }
            } header: {
                Text("Your accounts")
            } footer: {
                Text("Add your bank accounts, cards, e-wallets and cash. Balances update as you add, edit or delete transactions.")
            }
        }
        .listStyle(.insetGrouped)
        .themedListBackground()
        .navigationTitle("Accounts")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAddAccount = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add an account")
            }
        }
        .sheet(isPresented: $showAddAccount) { AccountEditorView(account: nil) }
        .sheet(item: $editing) { AccountEditorView(account: $0) }
    }

    private func accountLink(_ account: Account) -> some View {
        NavigationLink { TransactionsView(account: account) } label: { AccountRow(account: account) }
            .contextMenu {
                Button("Edit", systemImage: "pencil") { editing = account }
                if settings.mainAccountID != account.id {
                    Button("Set as main account", systemImage: "star") { settings.mainAccountID = account.id }
                }
            }
    }
}

struct AccountRow: View {
    let account: Account
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 12) {
            AccountBadge(account: account)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(account.displayName).font(.body.weight(.medium)).lineLimit(1)
                    if settings.mainAccountID == account.id { MainBadge() }
                }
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

/// Small "Main" tag shown next to the main account.
struct MainBadge: View {
    var body: some View {
        Text("Main")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.accentSoft, in: Capsule())
            .accessibilityLabel("Main account")
    }
}

struct AccountEditorView: View {
    let account: Account?
    /// Called after the account is deleted, e.g. to leave its detail page.
    var onDelete: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @State private var name = ""
    @State private var kind: AccountKind = .cash
    @State private var institution = ""
    @State private var balance: Decimal = 0
    @State private var isMain = false
    @State private var colorHex: String?
    @State private var confirmDelete = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Account name", text: $name).textInputAutocapitalization(.words)
                    Picker("Type", selection: $kind) {
                        ForEach(AccountKind.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                    TextField("Institution (optional)", text: $institution)
                    LabeledContent(kind.isLiability ? "Amount owed" : "Balance") {
                        CurrencyField(title: "0", value: $balance, currencyCode: settings.currencyCode)
                            .multilineTextAlignment(.trailing)
                    }
                }
                Section("Colour") {
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(AccountStyle.palette, id: \.self) { hex in
                                let selected = (colorHex ?? account.map { AccountStyle.defaultHex(for: $0.id) } ?? AccountStyle.palette[0]) == hex
                                Button { colorHex = hex } label: {
                                    Circle()
                                        .fill(Color(hex: hex).gradient)
                                        .frame(width: 32, height: 32)
                                        .overlay {
                                            if selected {
                                                Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                            }
                                        }
                                        .padding(3)
                                        .overlay { if selected { Circle().strokeBorder(Color(hex: hex), lineWidth: 2) } }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Colour \(hex)")
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)
                }
                Section {
                    Toggle("Main account", isOn: $isMain)
                } footer: {
                    Text("Your main account is picked automatically when you add an expense, and appears first on Home.")
                }
                if account != nil {
                    Section {
                        Button("Delete Account", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Transactions assigned to this account will also be deleted.")
                    }
                }
            }
            .themedListBackground()
            .navigationTitle(account == nil ? "New account" : "Edit account")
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
                colorHex = account.colorHex
                isMain = settings.mainAccountID == account.id
            }
            .confirmationDialog("Delete this account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let account {
                        if settings.mainAccountID == account.id { settings.mainAccountID = nil }
                        context.delete(account)
                    }
                    try? context.save()
                    dismiss()
                    onDelete?()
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
        target.kind = kind
        target.institution = institution.trimmingCharacters(in: .whitespaces).isEmpty ? nil : institution
        target.balance = balance
        if let colorHex { target.colorHex = colorHex } else if account == nil {
            // New accounts take the next colour not already used, so each one looks different.
            let used = Set((try? context.fetch(FetchDescriptor<Account>()))?.map { $0.colorHex ?? AccountStyle.defaultHex(for: $0.id) } ?? [])
            target.colorHex = AccountStyle.palette.first { !used.contains($0) } ?? AccountStyle.defaultHex(for: target.id)
        }
        if isMain {
            settings.mainAccountID = target.id
        } else if settings.mainAccountID == target.id {
            settings.mainAccountID = nil
        }
        try? context.save()
        dismiss()
    }
}
