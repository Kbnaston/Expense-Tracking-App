import Foundation
import SwiftData

enum Persistence {
    static let schema = Schema([
        Account.self,
        BudgetCategory.self,
        LedgerEntry.self,
        Bill.self,
        SavingsGoal.self,
        GoalContribution.self,
    ])

    /// On-device store. Not synced to iCloud. Signed-in users' data is also saved,
    /// encrypted, to their Pebble account by CloudSync.
    @MainActor static let container: ModelContainer = {
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            fatalError("Unable to open the data store: \(error)")
        }
    }()

    @MainActor static func inMemory() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
}
