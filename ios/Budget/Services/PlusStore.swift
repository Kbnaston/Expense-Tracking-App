import Foundation
import Observation
import StoreKit
import SwiftUI

/// What Pebble Plus unlocks. Everyday budgeting (safe to spend, quick add, budgets, bills,
/// alerts, export and Face ID) stays free.
enum PlusFeature: String, CaseIterable, Identifiable {
    case applePay, savingsCoach, insights, goals, themes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .applePay: "Apple Pay auto-add"
        case .savingsCoach: "Savings coach"
        case .insights: "Full insights"
        case .goals: "Unlimited goals"
        case .themes: "Every theme colour"
        }
    }

    var detail: String {
        switch self {
        case .applePay: "Tap to pay in a shop and Pebble adds it for you."
        case .savingsCoach: "A step-by-step plan for every goal, with budgets set for you."
        case .insights: "Month and year reviews, your habits and the spending calendar."
        case .goals: "Save for as many things as you like. Free includes \(PlusRules.freeGoalLimit)."
        case .themes: "Make Pebble yours with all \(AccentTheme.allCases.count) colours."
        }
    }

    var symbol: String {
        switch self {
        case .applePay: "wave.3.right"
        case .savingsCoach: "wand.and.stars"
        case .insights: "chart.bar.xaxis"
        case .goals: "target"
        case .themes: "paintpalette.fill"
        }
    }
}

/// The free limits, kept apart from StoreKit so they're easy to test.
enum PlusRules {
    static let freeGoalLimit = 2
    static let freeThemes: Set<AccentTheme> = [.pebble, .coral]

    static func canAddGoal(existing: Int, isPlus: Bool) -> Bool { isPlus || existing < freeGoalLimit }
    static func canUse(_ theme: AccentTheme, isPlus: Bool) -> Bool { isPlus || freeThemes.contains(theme) }
}

/// Sells and checks Pebble Plus with StoreKit 2. Everything happens on the iPhone with Apple;
/// there is no Pebble server. Purchases are verified by StoreKit's signed transactions.
@Observable
@MainActor
final class PlusStore {
    static let shared = PlusStore(settings: .shared)

    enum ProductID {
        static let monthly = "pebble.plus.monthly"
        static let yearly = "pebble.plus.yearly"
        static let lifetime = "pebble.plus.lifetime"
        static let all = [yearly, monthly, lifetime]
    }

    struct Plan: Identifiable {
        let id: String
        let title: String
        let price: String
        /// e.g. "$1.67 a month, billed yearly".
        let detail: String
        /// e.g. "7-day free trial", when the App Store offers one.
        let trial: String?
        let badge: String?
        let isSubscription: Bool
        let period: String
        let product: Product?
    }

    private(set) var plans: [Plan] = []
    private(set) var isLoading = false
    /// The products aren't on the App Store yet, so a debug build pretends to sell them.
    private(set) var isTestMode = false
    var errorMessage: String?

    var isPlus: Bool { settings.plusActive }

    private let settings: AppSettings
    private var updates: Task<Void, Never>?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// Call once at launch: listens for renewals, refunds and Ask to Buy approvals.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result { await transaction.finish() }
                await self?.refreshEntitlements()
            }
        }
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }
        let products = (try? await Product.products(for: ProductID.all)) ?? []
        guard !products.isEmpty else {
            #if DEBUG
            isTestMode = true
            plans = Self.testPlans
            #else
            plans = []
            #endif
            return
        }
        isTestMode = false
        plans = ProductID.all.compactMap { id in products.first { $0.id == id } }.map(Self.plan(for:))
    }

    func refreshEntitlements() async {
        var active = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               ProductID.all.contains(transaction.productID),
               transaction.revocationDate == nil {
                active = true
            }
        }
        #if DEBUG
        active = active || settings.plusTestUnlocked
        #endif
        settings.plusActive = active
        // A lapsed subscription goes back to a free colour.
        if !active, !PlusRules.canUse(settings.accentTheme, isPlus: false) { settings.accentTheme = .pebble }
    }

    /// Returns true when Plus is unlocked afterwards.
    func purchase(_ plan: Plan) async -> Bool {
        errorMessage = nil
        guard let product = plan.product else {
            #if DEBUG
            settings.plusTestUnlocked = true
            settings.plusActive = true
            return true
            #else
            errorMessage = "Pebble Plus isn't available right now. Please try again later."
            return false
            #endif
        }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    errorMessage = "Apple couldn't verify this purchase, so nothing was unlocked."
                    return false
                }
                await transaction.finish()
                await refreshEntitlements()
                return settings.plusActive
            case .pending:
                errorMessage = "Your purchase is waiting for approval. Pebble Plus unlocks as soon as it's approved."
                return false
            case .userCancelled:
                return false
            @unknown default:
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func restore() async {
        errorMessage = nil
        do { try await AppStore.sync() } catch {
            // Cancelling the Apple Account sign-in lands here; checking what's on the device is still useful.
        }
        await refreshEntitlements()
        if !settings.plusActive { errorMessage = "No Pebble Plus purchase was found for this Apple Account." }
    }

    #if DEBUG
    /// Undo a test purchase, to try the free version again.
    func resetTestPurchase() async {
        settings.plusTestUnlocked = false
        await refreshEntitlements()
    }
    #endif

    // MARK: Plans

    private static func plan(for product: Product) -> Plan {
        let trial = product.subscription?.introductoryOffer.flatMap { offer in
            offer.paymentMode == .freeTrial ? "\(describe(offer.period)) free trial" : nil
        }
        switch product.id {
        case ProductID.yearly:
            let monthly = (product.price / 12).formatted(product.priceFormatStyle)
            return Plan(id: product.id, title: "Yearly", price: product.displayPrice,
                        detail: "\(monthly) a month, billed yearly", trial: trial, badge: "Best value",
                        isSubscription: true, period: "year", product: product)
        case ProductID.monthly:
            return Plan(id: product.id, title: "Monthly", price: product.displayPrice,
                        detail: "Billed monthly", trial: trial, badge: nil,
                        isSubscription: true, period: "month", product: product)
        default:
            return Plan(id: product.id, title: "Lifetime", price: product.displayPrice,
                        detail: "Pay once, yours for good", trial: nil, badge: nil,
                        isSubscription: false, period: "", product: product)
        }
    }

    private static func describe(_ period: Product.SubscriptionPeriod) -> String {
        let unit: String = switch period.unit {
        case .day: "day"
        case .week: "week"
        case .month: "month"
        case .year: "year"
        @unknown default: "day"
        }
        return "\(period.value)-\(unit)"
    }

    private static let testPlans = [
        Plan(id: ProductID.yearly, title: "Yearly", price: "$19.99", detail: "$1.67 a month, billed yearly",
             trial: "7-day free trial", badge: "Best value", isSubscription: true, period: "year", product: nil),
        Plan(id: ProductID.monthly, title: "Monthly", price: "$2.99", detail: "Billed monthly",
             trial: nil, badge: nil, isSubscription: true, period: "month", product: nil),
        Plan(id: ProductID.lifetime, title: "Lifetime", price: "$39.99", detail: "Pay once, yours for good",
             trial: nil, badge: nil, isSubscription: false, period: "", product: nil),
    ]
}
