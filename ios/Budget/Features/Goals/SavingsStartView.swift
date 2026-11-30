import SwiftUI

/// The first page behind the wand: are you saving in general, or for something specific?
/// Each answer leads to its own planner in the same sheet.
struct SavingsStartView: View {
    private enum Choice { case general, specific }

    @Environment(\.dismiss) private var dismiss
    @State private var choice: Choice?

    var body: some View {
        switch choice {
        case .general:
            BudgetPlanWizard(onBack: back)
        case .specific:
            SavingsPlanView(onBack: back)
        case nil:
            start
        }
    }

    private func back() { withAnimation { choice = nil } }

    private var start: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("What are you saving for?").font(.title2.bold())
                        Text("Pebble asks a few quick questions, then does the maths for you.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 8)

                    option(symbol: "chart.pie.fill",
                           title: "Saving in general",
                           detail: "Spend less and save more each month. Pebble sets a budget for each category and tells you how much you can spend a day.") {
                        withAnimation { choice = .general }
                    }
                    option(symbol: "target",
                           title: "Saving for something",
                           detail: "A trip, a new phone or an emergency fund. Pebble works out how much to put aside each month and where to cut back.") {
                        withAnimation { choice = .specific }
                    }
                }
                .padding(20)
            }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func option(symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 48, height: 48)
                    .background(Theme.accentSoft, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .multilineTextAlignment(.leading)
            .card(padding: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
