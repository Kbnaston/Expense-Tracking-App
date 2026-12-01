import SwiftData
import SwiftUI

// MARK: - Month / year in review

/// A short recap of a month or a year.
struct ReviewCard: View {
    let title: String
    let comparedTo: String
    let review: Habits.Review
    let categories: [BudgetCategory]
    @Environment(AppSettings.self) private var settings

    private func category(_ id: UUID?) -> BudgetCategory? { categories.first { $0.id == id } }
    private func name(_ id: UUID?) -> String { category(id)?.name ?? "Uncategorized" }
    private func color(_ id: UUID?) -> Color { Color(hex: category(id)?.colorHex ?? "#8E8E93") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Spent").font(.subheadline).foregroundStyle(.secondary)
                        MoneyText(amount: review.spent).font(.title2.bold())
                    }
                    Spacer()
                    if let change = review.change { changeBadge(change) }
                }

                topCategories

                VStack(spacing: 10) {
                    if review.income > 0 {
                        row("banknote", "Saved",
                            review.saved >= 0 ? "\(settings.format(review.saved)) of \(settings.format(review.income))"
                                              : "\(settings.format(-review.saved)) over income",
                            tint: review.saved >= 0 ? Theme.positive : Theme.negative)
                    }
                    if let rise = review.biggestRise {
                        row("arrow.up.right", "Biggest increase", "\(name(rise.id)), +\(settings.format(rise.amount))")
                    }
                    if review.budgetsTotal > 0 {
                        row("checkmark.seal", "Budgets kept", "\(review.budgetsKept) of \(review.budgetsTotal)")
                    }
                    row("leaf", "No-spend days", "\(review.noSpendDays)")
                    if let place = review.topPlace, place.count >= 2 {
                        row("mappin", "Most visited", "\(place.name), \(place.count)×")
                    }
                }
            }
            .card(padding: 16, tint: Theme.accent)
        }
    }

    private func changeBadge(_ change: Double) -> some View {
        let less = change < 0
        let percent = Int((abs(change) * 100).rounded())
        return Label("\(percent)% \(less ? "less" : "more") than \(comparedTo)",
                     systemImage: less ? "arrow.down.right" : "arrow.up.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(less ? Theme.positive : Theme.warning)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background((less ? Theme.positive : Theme.warning).opacity(0.12), in: Capsule())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    /// A single bar split by the top three categories, with their names underneath.
    private var topCategories: some View {
        let top = review.topCategories
        let rest = max(review.spent - top.reduce(0) { $0 + $1.amount }, 0)
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(top) { item in
                        color(item.id).frame(width: max(geo.size.width * share(item.amount), 4))
                    }
                    if rest > 0 { Theme.subtleFill }
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            HStack(spacing: 12) {
                ForEach(top) { item in
                    HStack(spacing: 5) {
                        Circle().fill(color(item.id)).frame(width: 7, height: 7)
                        Text(name(item.id)).lineLimit(1)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Top spending: " + top.map { name($0.id) }.joined(separator: ", "))
    }

    private func share(_ amount: Decimal) -> CGFloat {
        review.spent > 0 ? CGFloat((amount / review.spent).doubleValue) : 0
    }

    private func row(_ symbol: String, _ label: String, _ value: String, tint: Color = .primary) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).fontWeight(.medium).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.subheadline)
    }
}

/// The year recap: shown in December (the year so far) and January (last year).
struct YearReviewSection: View {
    let year: DateInterval
    let title: String
    @Query private var entries: [LedgerEntry]
    @Query private var categories: [BudgetCategory]

    init(year: DateInterval, title: String) {
        self.year = year
        self.title = title
        // The year itself plus the one before, for the comparison.
        let start = Calendar.current.date(byAdding: .year, value: -1, to: year.start) ?? year.start
        let end = year.end
        _entries = Query(filter: #Predicate<LedgerEntry> { $0.date >= start && $0.date < end })
    }

    var body: some View {
        let calendar = Calendar.current
        let previous = DateInterval(start: calendar.date(byAdding: .year, value: -1, to: year.start) ?? year.start, end: year.start)
        if let review = Habits.review(entries.map(Insights.Txn.init), interval: year, previous: previous, isMonth: false) {
            ReviewCard(title: title, comparedTo: "last year", review: review, categories: categories)
        }
    }
}

// MARK: - Spending calendar

struct SpendingCalendarView: View {
    @State private var month = Date.now
    @Query(SpendingCalendarView.firstEntry) private var first: [LedgerEntry]

    static var firstEntry: FetchDescriptor<LedgerEntry> {
        var descriptor = FetchDescriptor<LedgerEntry>(sortBy: [SortDescriptor(\.date)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                MonthPicker(month: $month).frame(maxWidth: .infinity)
                CalendarMonth(month: month, trackingSince: first.first.map { Calendar.current.startOfDay(for: $0.date) })
                    .id(MonthRange.interval(containing: month).start)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .navigationTitle("Spending calendar")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CalendarMonth: View {
    let month: Date
    let trackingSince: Date?
    @Query private var entries: [LedgerEntry]
    @State private var selected: Date?

    private let calendar = Calendar.current
    private var interval: DateInterval { MonthRange.interval(containing: month) }
    private var isCurrentMonth: Bool { calendar.isDate(month, equalTo: .now, toGranularity: .month) }

    init(month: Date, trackingSince: Date?) {
        self.month = month
        self.trackingSince = trackingSince
        let range = MonthRange.interval(containing: month)
        let start = range.start, end = range.end
        _entries = Query(filter: #Predicate<LedgerEntry> { $0.date >= start && $0.date < end }, sort: \LedgerEntry.date)
    }

    var body: some View {
        let days = Habits.days(in: interval, txns: entries.map(Insights.Txn.init))
        let levels = Habits.intensity(days)
        let noSpend = Habits.noSpendSummary(days, trackingSince: trackingSince)

        VStack(spacing: 16) {
            HStack(spacing: 12) {
                stat("\(noSpend.count)", "No-spend days")
                if isCurrentMonth { stat("\(noSpend.current)", "Day streak") }
                stat("\(noSpend.best)", "Best streak")
            }

            VStack(spacing: 10) {
                grid(days: days, levels: levels)
                legend
            }
            .card(padding: 14)

            if let selected { dayDetail(selected) }
            else {
                Text("Tap a day to see what you spent.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private func grid(days: [Habits.Day], levels: [Date: Int]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        let leading = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: interval.start)?.count ?? 30
        let byDate = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0) })
        // Each part of the grid gets its own ids; overlapping ids would make SwiftUI drop cells.
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Array(weekdaySymbols.enumerated()).map { ("weekday-\($0.offset)", $0.element) }, id: \.0) { item in
                Text(item.1).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach((0..<leading).map { "blank-\($0)" }, id: \.self) { _ in
                Color.clear.frame(height: 40)
            }
            ForEach((0..<count).map { "day-\($0)" }, id: \.self) { key in
                let date = calendar.date(byAdding: .day, value: Int(key.dropFirst(4))!, to: interval.start)!
                cell(date: date, day: byDate[date], level: levels[date] ?? 0)
            }
        }
    }

    @ViewBuilder
    private func cell(date: Date, day: Habits.Day?, level: Int) -> some View {
        let number = calendar.component(.day, from: date)
        let tracked = day != nil && date >= (trackingSince ?? .distantFuture)
        let noSpend = tracked && level == 0
        let isSelected = selected == date
        Button {
            withAnimation(.snappy) { selected = isSelected ? nil : date }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(fill(level: level, noSpend: noSpend))
                Text("\(number)")
                    .font(.footnote.weight(calendar.isDateInToday(date) ? .bold : .regular))
                    .foregroundStyle(day == nil ? Color.secondary.opacity(0.5) : (level >= 3 ? .white : .primary))
                if noSpend {
                    Image(systemName: "leaf.fill").font(.system(size: 7)).foregroundStyle(Theme.positive)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(4)
                }
            }
            .frame(height: 40)
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .disabled(day == nil)
        .accessibilityLabel(accessibility(date: date, day: day, noSpend: noSpend))
    }

    private func fill(level: Int, noSpend: Bool) -> Color {
        switch level {
        case 1: Theme.accent.opacity(0.18)
        case 2: Theme.accent.opacity(0.38)
        case 3: Theme.accent.opacity(0.65)
        case 4: Theme.accent.opacity(0.92)
        default: noSpend ? Theme.positive.opacity(0.12) : Theme.subtleFill.opacity(0.6)
        }
    }

    private func accessibility(date: Date, day: Habits.Day?, noSpend: Bool) -> String {
        let label = date.formatted(.dateTime.day().month(.wide))
        guard let day else { return label }
        return noSpend ? "\(label), no spending" : "\(label), \(day.purchases) purchase\(day.purchases == 1 ? "" : "s")"
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text("Less").font(.caption2).foregroundStyle(.secondary)
            ForEach(1...4, id: \.self) { level in
                RoundedRectangle(cornerRadius: 3).fill(fill(level: level, noSpend: false)).frame(width: 14, height: 14)
            }
            Text("More").font(.caption2).foregroundStyle(.secondary)
            Spacer()
            Image(systemName: "leaf.fill").font(.caption2).foregroundStyle(Theme.positive)
            Text("No-spend day").font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func dayDetail(_ date: Date) -> some View {
        let items = entries.filter { calendar.isDate($0.date, inSameDayAs: date) && $0.kind == .expense && !$0.isExcluded }
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            if items.isEmpty {
                Label("No spending this day. Nice.", systemImage: "leaf")
                    .font(.subheadline).foregroundStyle(Theme.positive)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card(padding: 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { entry in
                        TransactionRow(entry: entry).padding(.vertical, 6)
                        if entry.id != items.last?.id { Divider() }
                    }
                }
                .card(padding: 12)
            }
        }
    }
}

// MARK: - Little habits

struct LittleHabitsView: View {
    @Environment(AppSettings.self) private var settings
    @Query(InsightsView.recentEntries) private var entries: [LedgerEntry]
    @Query private var bills: [Bill]

    static let smallThreshold: Decimal = 10

    var body: some View {
        let txns = entries.map(Insights.Txn.init)
        let small = Habits.smallPurchases(txns, threshold: Self.smallThreshold)
        let places = Habits.frequentPlaces(txns)
        let week = Habits.weekPattern(txns, bills: bills.map(Insights.BillInfo.init))

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Small things you do often add up. Here's what the last few weeks say about yours.")
                    .font(.subheadline).foregroundStyle(.secondary)

                if small == nil && places.isEmpty && week == nil {
                    ContentUnavailableView("Not enough yet", systemImage: "sparkles",
                                           description: Text("Add a few weeks of spending to see your habits."))
                }
                if let small { smallSection(small) }
                if !places.isEmpty { placesSection(places) }
                if let week { weekSection(week) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(Theme.background)
        .navigationTitle("Little habits")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func smallSection(_ small: Habits.SmallPurchases) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Purchases under \(settings.compact(Self.smallThreshold))")
            VStack(alignment: .leading, spacing: 6) {
                MoneyText(amount: small.total).font(.title2.bold())
                Text("on \(small.count) small purchases in the last 30 days")
                    .font(.subheadline).foregroundStyle(.secondary)
                Divider().padding(.vertical, 4)
                Label("That's about \(settings.format(small.perYear)) a year.", systemImage: "calendar")
                    .font(.subheadline.weight(.medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 16)
        }
    }

    private func placesSection(_ places: [Habits.Place]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Your regulars")
            VStack(spacing: 0) {
                ForEach(places) { place in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(place.count) visits in 30 days").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        MoneyText(amount: place.total).font(.subheadline.weight(.semibold))
                    }
                    .padding(.vertical, 8)
                    if place.id != places.last?.id { Divider() }
                }
            }
            .card(padding: 14)
        }
    }

    private func weekSection(_ week: Habits.WeekPattern) -> some View {
        let maxValue = max(week.weekdayAverage, week.weekendAverage, 1)
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Weekdays vs weekends")
            VStack(alignment: .leading, spacing: 12) {
                bar("Weekday", week.weekdayAverage, of: maxValue, tint: Theme.accent.opacity(0.45))
                bar("Weekend", week.weekendAverage, of: maxValue, tint: Theme.accent)
                if let ratio = week.ratio {
                    Text(sentence(ratio)).font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Average everyday spending per day over the last 8 weeks, not counting bills.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .card(padding: 16)
        }
    }

    private func sentence(_ ratio: Double) -> String {
        switch ratio {
        case 1.2...: "You spend about \(String(format: "%.1f", ratio))× as much on a weekend day. Planning weekends ahead is an easy place to save."
        case ..<0.83: "You spend more on weekdays. Workday lunches and commutes are worth a look."
        default: "Your spending is about the same on weekdays and weekends."
        }
    }

    private func bar(_ label: String, _ value: Decimal, of maxValue: Decimal, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Text("\(settings.format(value)) a day").font(.subheadline.weight(.medium)).monospacedDigit()
            }
            ProgressBar(value: (value / maxValue).doubleValue, tint: tint, height: 8)
        }
    }
}

// MARK: - Insights entry points

/// Two rows on the Insights page that open the calendar and little habits.
struct HabitsSection: View {
    let entries: [LedgerEntry]
    @Environment(AppSettings.self) private var settings
    @Query(SpendingCalendarView.firstEntry) private var first: [LedgerEntry]

    var body: some View {
        let txns = entries.map(Insights.Txn.init)
        let month = MonthRange.interval(containing: .now)
        let noSpend = Habits.noSpendSummary(Habits.days(in: month, txns: txns),
                                            trackingSince: first.first.map { Calendar.current.startOfDay(for: $0.date) })
        let small = Habits.smallPurchases(txns, threshold: LittleHabitsView.smallThreshold)

        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Your habits")
            VStack(spacing: 0) {
                NavigationLink { SpendingCalendarView() } label: {
                    row("calendar", "Spending calendar",
                        noSpend.current > 1 ? "\(noSpend.count) no-spend days this month · \(noSpend.current)-day streak"
                                            : "\(noSpend.count) no-spend day\(noSpend.count == 1 ? "" : "s") this month")
                }
                Divider().padding(.leading, 44)
                NavigationLink { LittleHabitsView() } label: {
                    row("cup.and.saucer", "Little habits",
                        small.map { "\(settings.format($0.total)) on small buys in 30 days" } ?? "Small buys, regular places, weekends")
                }
            }
            .buttonStyle(.plain)
            .card(padding: 12)
        }
    }

    private func row(_ symbol: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Theme.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
