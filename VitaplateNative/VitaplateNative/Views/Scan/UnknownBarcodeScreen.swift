import SwiftData
import SwiftUI

/// A barcode that could not be turned into a product: create it, link it to a food you know, or log only calories.
/// When the database could not be reached, it says so. That is not the same as a product that does not exist.
struct UnknownBarcodeScreen: View {
    enum Reason: Hashable { case notFound, offline, busy, unavailable }

    let code: String
    let reason: Reason
    let onCreate: () -> Void
    let onLink: () -> Void
    let onCalories: () -> Void
    let onScanAgain: () -> Void
    let onRetry: () async -> Void

    @State private var isRetrying = false

    private var title: String {
        switch reason {
        case .notFound: String(localized: "We do not know this product yet")
        case .offline: String(localized: "No connection")
        case .busy: String(localized: "Too many lookups in a minute")
        case .unavailable: String(localized: "Open Food Facts does not answer")
        }
    }

    private var message: String {
        switch reason {
        case .notFound:
            String(localized: "Barcode \(code). Do one of these once, and the next scan finds it.")
        case .offline:
            String(localized: "Barcode \(code) could not be looked up, so we do not know yet if the product exists. Try again when you are online, or do one of these now.")
        case .busy:
            String(localized: "Barcode \(code) could not be looked up. Wait a minute and try again, or do one of these now.")
        case .unavailable:
            String(localized: "Barcode \(code) could not be looked up. Try again later, or do one of these now.")
        }
    }

    var body: some View {
        VPDetailScreen(title: reason == .notFound ? String(localized: "New barcode") : String(localized: "Barcode")) {
            VStack(alignment: .leading, spacing: VPSpacing.xs) {
                Text(title).vpText(.metricMedium).accessibilityAddTraits(.isHeader)
                Text(message).vpText(.body, color: VPColor.inkMuted)
            }
            .padding(.horizontal, VPSpacing.xxs)
            .padding(.bottom, VPSpacing.xs)
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    option("plus", String(localized: "Create it"), String(localized: "Fill in the values from the label"), onCreate)
                    VPLine().padding(.horizontal, VPSpacing.m)
                    option("link", String(localized: "Link it to a food you know"), String(localized: "Search and pick, for example the same product in a bigger pack"), onLink)
                    VPLine().padding(.horizontal, VPSpacing.m)
                    option("text.alignleft", String(localized: "Log only the calories"), String(localized: "Quick, without saving the product"), onCalories)
                }
            }
            if reason != .notFound {
                Button {
                    isRetrying = true
                    Task {
                        await onRetry()
                        isRetrying = false
                    }
                } label: {
                    if isRetrying { ProgressView().tint(VPColor.ink) } else { Text(String(localized: "Try again")) }
                }
                .buttonStyle(.vpSecondary)
                .disabled(isRetrying)
            }
            Button(action: onScanAgain) {
                Label(String(localized: "Scan again"), systemImage: "barcode.viewfinder")
            }
            .buttonStyle(.vpSecondary)
        } bar: {
            EmptyView()
        }
    }

    private func option(_ icon: String, _ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: VPSpacing.s) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(VPColor.honeyData)
                    .frame(width: VPSize.touchMin, height: VPSize.touchMin)
                    .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).vpText(.bodyStrong)
                    Text(detail).vpText(.small, color: VPColor.inkMuted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: VPSpacing.xs)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(VPColor.inkMuted)
                    .accessibilityHidden(true)
            }
            .padding(VPSpacing.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// Link a barcode to a food that is already on this device.
struct LinkFoodScreen: View {
    let code: String
    let onLinked: (Food) -> Void

    @Query(sort: \Food.name) private var foods: [Food]
    @Environment(\.modelContext) private var context
    @State private var search = ""

    private var found: [Food] {
        foods.filter { FoodSearch.matches(query: search, name: $0.name, brand: $0.brand) }
    }

    var body: some View {
        VPDetailScreen(title: String(localized: "Link to a food")) {
            Text(String(localized: "Pick the food that barcode \(code) belongs to. The next scan opens it directly."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
            VPSearchField(prompt: String(localized: "Search your foods"), text: $search)
            if found.isEmpty {
                VPCard {
                    VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                        Text(foods.isEmpty ? String(localized: "No foods yet") : String(localized: "No food found"))
                            .vpText(.bodyStrong)
                        Text(String(localized: "Go back and create the product instead."))
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VPCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(found.enumerated()), id: \.element.id) { index, food in
                            if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                            Button { link(food) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(food.name).vpText(.body).multilineTextAlignment(.leading)
                                    Text(food.brand.isEmpty
                                        ? String(localized: "\(DisplayFormat.whole(food.kcalPer100)) kcal per 100 \(food.unit.rawValue)")
                                        : String(localized: "\(food.brand) · \(DisplayFormat.whole(food.kcalPer100)) kcal per 100 \(food.unit.rawValue)"))
                                        .vpText(.small, color: VPColor.inkMuted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, VPSpacing.m)
                                .padding(.vertical, VPSpacing.s)
                                .frame(minHeight: 64)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        } bar: {
            EmptyView()
        }
    }

    private func link(_ food: Food) {
        if !food.barcodes.contains(where: { Barcode.same($0, code) }) {
            food.barcodes.append(code)
            try? context.save()
        }
        onLinked(food)
    }
}
