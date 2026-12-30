import Foundation

/// What the server says about Progressa Pro for the signed-in user.
struct ProgressaSubscription: Codable, Equatable {
    var isPro: Bool
    var tier: String?
    /// "apple", or "manual" for access that was given without a purchase.
    var provider: String?
    var billingPeriod: String?
    /// The next payment when it renews, otherwise the end of access.
    var currentPeriodEnd: Date?
    /// nil: Apple has not told the server yet.
    var willRenew: Bool?

    var isFromApple: Bool { provider == "apple" }
}

/// The last answer of the server, kept for when it cannot be reached.
struct StoredSubscription: Codable, Equatable {
    static let renewalGrace: TimeInterval = 7 * 86_400
    static let unknownEndGrace: TimeInterval = 30 * 86_400

    var subscription: ProgressaSubscription
    var checkedAt: Date

    /// A subscription that renews probably did so while the phone was offline, so it gets a week extra.
    func isStillPro(at now: Date) -> Bool {
        guard subscription.isPro else { return false }
        guard let end = subscription.currentPeriodEnd else { return now < checkedAt.addingTimeInterval(Self.unknownEndGrace) }
        return now < (subscription.willRenew == false ? end : end.addingTimeInterval(Self.renewalGrace))
    }
}

enum ProPeriod: String, CaseIterable, Identifiable {
    case yearly, monthly

    var id: Self { self }
    var productId: String {
        switch self {
        case .yearly: "progressa_pro_annual_billing"
        case .monthly: "progressa_pro_monthly_billing"
        }
    }
    var title: String { self == .yearly ? "Yearly" : "Monthly" }
    var unit: String { self == .yearly ? "year" : "month" }

    init?(productId: String) {
        guard let period = Self.allCases.first(where: { $0.productId == productId }) else { return nil }
        self = period
    }
}

/// A subscription as the App Store sells it here; the price is only ever the one StoreKit gives.
struct ProProduct: Identifiable, Equatable {
    let period: ProPeriod
    let price: Decimal
    let displayPrice: String
    var id: String { period.productId }
    var priceText: String { "\(displayPrice) per \(period.unit)" }

    /// Whole percents a year costs less than twelve months, or nil when it does not.
    static func yearlySaving(_ products: [ProProduct]) -> Int? {
        guard let year = products.first(where: { $0.period == .yearly })?.price,
              let month = products.first(where: { $0.period == .monthly })?.price, month > 0 else { return nil }
        let percent = Int((1 - NSDecimalNumber(decimal: year / (month * 12)).doubleValue) * 100)
        return percent > 0 ? percent : nil
    }
}

/// What Pro adds. Everything else in the app is free.
enum ProFeature: CaseIterable, Identifiable {
    case fullHistory, progressIndex, muscleGroups, plateaus, noAds

    /// Strength progress that everyone can see: 3 months.
    static let freeWeeks = 13

    var id: Self { self }
    var title: String {
        switch self {
        case .fullHistory: "Your full strength history"
        case .progressIndex: "Progress Index"
        case .muscleGroups: "Sets and volume per muscle group"
        case .plateaus: "Plateau detection"
        case .noAds: "No ads"
        }
    }
    var text: String {
        switch self {
        case .fullHistory: "Estimated 1RM per exercise from your first workout until now. The last 3 months are free."
        case .progressIndex: "One number per exercise, per muscle group and for all your training, against where you started."
        case .muscleGroups: "Hard sets per week against your average, and what you lifted per muscle group in the last 4 weeks."
        case .plateaus: "Exercises you still train but that have not become stronger for 6 weeks or longer."
        case .noAds: "Stats, My exercises and Appearance without banners."
        }
    }
    var systemImage: String {
        switch self {
        case .fullHistory: "chart.line.uptrend.xyaxis"
        case .progressIndex: "chart.bar.fill"
        case .muscleGroups: "figure.strengthtraining.traditional"
        case .plateaus: "equal.circle"
        case .noAds: "rectangle.slash"
        }
    }
}
