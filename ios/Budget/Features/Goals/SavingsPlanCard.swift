import SwiftData
import SwiftUI

/// Home card for the savings plan the user chose to show there.
struct SavingsPlanCard: View {
    let goal: SavingsGoal
    @Environment(AppSettings.self) private var settings
    @State private var showDeposit = false

    /// Saved this calendar month (deposits minus withdrawals).
    private var savedThisMonth: Decimal {
        let month = MonthRange.interval(containing: .now)
        return goal.contributions.filter { $0.date >= month.start && $0.date < month.end }.reduce(0) { $0 + $1.amount }
    }

    /// This month's share, worked out from where the goal stood when the month began,
    /// so it doesn't shrink as you add money.
    private var monthlyTarget: Decimal? {
        let start = MonthRange.interval(containing: .now).start
        return GoalMath.monthlyNeeded(target: goal.target, saved: goal.saved - savedThisMonth, deadline: goal.targetDate, now: start)
            .map(SavingsPlanner.roundUp)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Savings plan")
            NavigationLink { GoalDetailView(goal: goal) } label: {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            ProgressRing(progress: goal.progress, color: Color(hex: goal.colorHex), lineWidth: 6)
                            Image(systemName: goal.isComplete ? "checkmark" : goal.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(hex: goal.colorHex))
                        }
                        .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(goal.name).font(.headline)
                            Text("\(settings.format(goal.saved)) of \(settings.format(goal.target))")
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        if let date = goal.targetDate {
                            Text(date.formatted(.dateTime.month(.abbreviated).year()))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if goal.isComplete {
                        Label("Goal reached. Nice work!", systemImage: "party.popper")
                            .font(.subheadline.weight(.medium)).foregroundStyle(Theme.positive)
                    } else if let target = monthlyTarget, target > 0 {
                        let progress = (max(savedThisMonth, 0) / target).doubleValue
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("This month").font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(settings.format(max(savedThisMonth, 0))) of \(settings.format(target))")
                                    .font(.subheadline.weight(.medium)).monospacedDigit()
                            }
                            ProgressBar(value: progress, tint: progress >= 1 ? Theme.positive : Theme.accent)
                        }
                    }

                    if !goal.isComplete, let next = goal.plan?.nextStep {
                        Label {
                            Text("Next: \(next.title)").lineLimit(2)
                        } icon: {
                            Image(systemName: next.symbol).foregroundStyle(Theme.accent)
                        }
                        .font(.subheadline)
                    }

                    if !goal.isComplete {
                        Button { showDeposit = true } label: {
                            Label("Add money", systemImage: "plus").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
                .card(padding: 16)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Remove from Home", systemImage: "eye.slash") { settings.homePlanGoalID = nil }
            }
        }
        .sheet(isPresented: $showDeposit) { ContributionSheet(goal: goal, mode: .deposit) }
    }
}
