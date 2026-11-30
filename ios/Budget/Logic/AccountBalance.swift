import Foundation

/// Keeps account balances in step with the transactions you add, edit or delete.
enum AccountBalance {
    /// The change a transaction makes to its account's balance (as shown in the app).
    /// Spending lowers a bank balance but raises what's owed on a card; income does the opposite.
    static func delta(kind: EntryKind, amount: Decimal, account: Account) -> Decimal {
        guard kind != .transfer else { return 0 }
        let intoAccount = kind == .income
        let sign: Decimal = intoAccount != account.kind.isLiability ? 1 : -1
        return sign * amount
    }

    /// Applies (or, with `reversing`, undoes) a transaction's effect on its account.
    static func apply(kind: EntryKind, amount: Decimal, to account: Account?, reversing: Bool = false) {
        guard let account else { return }
        let change = delta(kind: kind, amount: amount, account: account)
        account.balance += reversing ? -change : change
    }

    static func apply(_ entry: LedgerEntry, reversing: Bool = false) {
        apply(kind: entry.kind, amount: entry.amount, to: entry.account, reversing: reversing)
    }
}
