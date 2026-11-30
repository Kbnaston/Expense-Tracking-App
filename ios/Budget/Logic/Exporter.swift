import Foundation

/// Plain values for export, decoupled from SwiftData so they are easy to test.
struct ExportRow: Codable, Equatable {
    var date: Date
    var merchant: String
    var category: String
    var account: String
    var kind: String
    var amount: Decimal
    var currency: String
    var pending: Bool
    var excluded: Bool
    var note: String
}

enum CSVExporter {
    static let header = ["Date", "Merchant", "Category", "Account", "Type", "Amount", "Currency", "Pending", "Excluded", "Note"]

    static func csv(_ rows: [ExportRow]) -> String {
        let dateFormat = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
        var lines = [header.joined(separator: ",")]
        for row in rows {
            let signed = row.kind == EntryKind.expense.rawValue ? -row.amount : row.amount
            lines.append([
                row.date.formatted(dateFormat),
                row.merchant,
                row.category,
                row.account,
                row.kind,
                NSDecimalNumber(decimal: signed).stringValue,
                row.currency,
                row.pending ? "yes" : "no",
                row.excluded ? "yes" : "no",
                row.note,
            ].map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// RFC 4180 quoting, plus neutralising leading = + - @ so spreadsheet apps never run
    /// a merchant name as a formula (CSV injection).
    static func escape(_ field: String) -> String {
        var value = field
        if let first = value.first, "=+-@\t\r".contains(first), Decimal(string: value) == nil {
            value = "'" + value
        }
        if value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}

/// Full JSON backup of everything stored on the device.
struct BackupDocument: Codable {
    struct AccountDTO: Codable { var name: String; var kind: String; var institution: String?; var balance: Decimal; var currency: String; var linked: Bool }
    struct CategoryDTO: Codable { var name: String; var monthlyLimit: Decimal?; var isIncome: Bool }
    struct BillDTO: Codable { var name: String; var amount: Decimal; var nextDueDate: Date; var frequency: String; var isSubscription: Bool; var isAutoPay: Bool; var category: String? }
    struct GoalDTO: Codable { var name: String; var target: Decimal; var saved: Decimal; var targetDate: Date?; var contributions: [ContributionDTO] }
    struct ContributionDTO: Codable { var amount: Decimal; var date: Date; var note: String }

    var exportedAt: Date
    var appVersion: String
    var accounts: [AccountDTO]
    var categories: [CategoryDTO]
    var transactions: [ExportRow]
    var bills: [BillDTO]
    var goals: [GoalDTO]

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}
