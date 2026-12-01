import SwiftData
import SwiftUI

/// Colours and badges that tell accounts apart.
enum AccountStyle {
    /// Deep, saturated colours that keep white text readable.
    static let palette = [
        "#2F6BD8", "#12808A", "#3B8257", "#6A5ACD", "#C2476F",
        "#D85A30", "#1F3A68", "#B7791F", "#8E3FB0", "#4A4A48",
    ]

    /// A palette colour picked from the account's ID, so it stays the same every time.
    static func defaultHex(for id: UUID) -> String {
        let sum = id.uuidString.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count]
    }

    /// Gives every account without a colour its own one, oldest first, skipping colours already
    /// in use, so accounts look different from each other.
    @MainActor
    static func assignMissingColors(_ context: ModelContext) {
        let accounts = (try? context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        var used = Set(accounts.compactMap(\.colorHex))
        var changed = false
        for account in accounts where account.colorHex == nil {
            let hex = palette.first { !used.contains($0) } ?? palette[used.count % palette.count]
            account.colorHex = hex
            used.insert(hex)
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Letters for the badge: an all-caps short name is kept as is ("DBS", "UOB"),
    /// otherwise the first letters of the first two words ("Bank of America" → "BO").
    static func monogram(institution: String?, name: String) -> String {
        let source = institution?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? name
        let words = source.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let first = words.first else { return "?" }
        if first.count <= 4, first == first.uppercased(), first.contains(where: \.isLetter) { return first }
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.joined()
    }
}

/// A rounded tile in the account's colour with the bank's letters, used wherever accounts are listed.
struct AccountBadge: View {
    let account: Account
    var size: CGFloat = 38

    var body: some View {
        let text = account.monogram
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(account.color.gradient)
            .frame(width: size, height: size)
            .overlay {
                if account.institution?.isEmpty == false {
                    Text(text)
                        .font(.system(size: size * (text.count > 2 ? 0.3 : 0.38), weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.6)
                        .padding(3)
                } else {
                    Image(systemName: account.kind.symbol)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
