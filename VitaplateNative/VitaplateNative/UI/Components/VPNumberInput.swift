import SwiftUI
import UIKit

/// The one way to enter a number: portions, plan, goal and recipes.
///
/// - Tap the number: the keyboard opens with the value selected, so typing replaces it.
/// - Comma and point both work as the decimal mark.
/// - `value` follows along while typing, so everything on screen recalculates.
/// - Empty or invalid when the keyboard closes: the previous value comes back.
///   Outside the limits: the nearest limit.
/// - − and + keep working next to it, and keep counting while held down.
/// - 'Done' sits above the number pad.
struct VPNumberInput: View {
    enum Size {
        /// Portion, goal, rest-day maximum.
        case large
        /// 'Extra on those days', servings.
        case medium
        /// Inside a row: macros on Plan, ingredient amounts.
        case compact

        var style: VPTextStyle {
            switch self {
            case .large: .metricInput
            case .medium: .metricMedium
            case .compact: .metric
            }
        }

        var buttonDiameter: CGFloat {
            switch self {
            case .large, .medium: 52
            case .compact: VPSize.touchMin
            }
        }
    }

    /// What the number is, for VoiceOver: "Amount", "Goal weight".
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    /// How many decimals can be typed and are kept.
    var decimals: Int = 0
    /// Always show all decimals: 80.0 kg, 0.15 kg.
    var alwaysShowsDecimals = false
    var unit: String? = nil
    var size: Size = .large
    var showsSteppers = true
    /// Steppers at both edges with the number centred, or packed together at the trailing side.
    var spreads = true

    @State private var text = ""
    @State private var valueBeforeEditing: Double = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: VPSpacing.xxs) {
            if showsSteppers {
                VPIconButton(systemImage: "minus", label: String(localized: "Decrease \(label)"), diameter: size.buttonDiameter, repeats: true) {
                    nudge(up: false)
                }
                .disabled(value <= range.lowerBound)
            }
            if spreads { Spacer(minLength: 0) }
            field
            if spreads { Spacer(minLength: 0) }
            if showsSteppers {
                VPIconButton(systemImage: "plus", label: String(localized: "Increase \(label)"), diameter: size.buttonDiameter, repeats: true) {
                    nudge(up: true)
                }
                .disabled(value >= range.upperBound)
            }
        }
        .onAppear { text = display(value) }
        .onChange(of: isFocused) { _, focused in
            focused ? beginEditing() : endEditing()
        }
        .onChange(of: text) { _, newText in
            // Everything on screen follows along while typing.
            guard isFocused, let typed = NumberEntry.parse(newText), typed != value else { return }
            value = typed
        }
        .onChange(of: value) { _, newValue in
            // Steppers, presets or another control changed the value.
            guard !isFocused else { return }
            text = display(newValue)
        }
        .toolbar { keyboardDone }
    }

    private var field: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: VPSpacing.xs) {
                TextField("", text: $text)
                    .keyboardType(decimals > 0 ? .decimalPad : .numberPad)
                    .multilineTextAlignment(.center)
                    .vpText(size.style)
                    .focused($isFocused)
                    .fixedSize()
                    .frame(minWidth: 28)
                    .accessibilityLabel(label)
                    .accessibilityValue(unit.map { "\(text) \($0)" } ?? text)
                if let unit {
                    Text(unit)
                        .vpText(size == .compact ? .body : .cardTitle, color: VPColor.inkMuted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, size == .compact ? 2 : VPSpacing.xxs)
            // The line under a number says: this can be typed.
            Rectangle()
                .fill(VPColor.honeyData)
                .frame(height: 2)
                .accessibilityHidden(true)
        }
        .fixedSize()
        .frame(minHeight: VPSize.touchMin)
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        // These numbers are already 24 to 48 pt and sit between two buttons on one line,
        // so they stop growing where the row would no longer fit the screen.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var keyboardDone: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            if isFocused {
                Spacer()
                Button(String(localized: "Done")) { isFocused = false }
                    .font(VPTextStyle.bodyStrong.font)
                    .tint(VPColor.honeyText)
            }
        }
    }

    private func beginEditing() {
        valueBeforeEditing = value
        text = editable(value)
        // Select the whole value so the first key replaces it.
        DispatchQueue.main.async {
            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
        }
    }

    private func endEditing() {
        let committed = rounded(NumberEntry.commit(text, previous: valueBeforeEditing, range: range))
        value = committed
        text = display(committed)
    }

    private func nudge(up: Bool) {
        let next = NumberEntry.step(value, by: step, up: up, range: range)
        value = next
        if isFocused {
            valueBeforeEditing = next
            text = editable(next)
        }
    }

    private func rounded(_ number: Double) -> Double {
        let factor = pow(10, Double(decimals))
        return (number * factor).rounded() / factor
    }

    /// Shown when not typing: grouped and rounded, in the region of the device.
    private func display(_ number: Double) -> String {
        alwaysShowsDecimals
            ? DisplayFormat.number(number, decimals: decimals)
            : DisplayFormat.amount(number, maxDecimals: decimals)
    }

    /// Shown while typing: no thousands separator, which would read as a decimal mark.
    private func editable(_ number: Double) -> String {
        alwaysShowsDecimals
            ? DisplayFormat.number(number, decimals: decimals, grouping: false)
            : number.formatted(.number.precision(.fractionLength(0...decimals)).grouping(.never))
    }
}
