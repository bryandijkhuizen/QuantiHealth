import SwiftUI

/// A small heading above a card: 'OFTEN AT DINNER'.
struct VPSectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .vpText(.label, color: VPColor.inkMuted)
            .padding(.horizontal, VPSpacing.xxs)
            .padding(.top, VPSpacing.s)
            .accessibilityAddTraits(.isHeader)
    }
}

struct VPSearchField: View {
    let prompt: String
    @Binding var text: String
    /// Runs when Search is tapped on the keyboard.
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: VPSpacing.s) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(VPColor.inkMuted)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(VPColor.inkMuted))
                .vpText(.body)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(VPColor.inkMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear search"))
            }
        }
        .padding(.horizontal, VPSpacing.m)
        .frame(minHeight: VPSize.buttonHeight)
        .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
    }
}

/// A line of text in a raised box: the name of a food.
struct VPTextField: View {
    let label: String
    @Binding var text: String

    var body: some View {
        TextField("", text: $text)
            .vpText(.body)
            .padding(.horizontal, VPSpacing.m)
            .frame(minHeight: 48)
            .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
            .accessibilityLabel(label)
    }
}

/// A row with a name, a boxed number and its unit: the values per 100 g on Add your own.
/// The value is `nil` while the box is empty. Comma and point both work.
struct VPValueRow: View {
    let label: String
    @Binding var value: Double?
    let unit: String
    var decimals = 1

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: VPSpacing.s) {
            Text(label).vpText(.body)
            Spacer(minLength: VPSpacing.xs)
            TextField("", text: $text)
                .keyboardType(decimals > 0 ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .vpText(.bodyStrong)
                .focused($isFocused)
                .padding(.horizontal, VPSpacing.s)
                .frame(width: 88)
                .frame(minHeight: VPSize.touchMin)
                .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
                .accessibilityLabel(label)
                .accessibilityValue("\(text) \(unit)")
            Text(unit)
                .vpText(.body, color: VPColor.inkMuted)
                .frame(width: 34, alignment: .leading)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .onAppear { text = value.map(show) ?? "" }
        .onChange(of: text) { _, newText in
            guard isFocused else { return }
            value = NumberEntry.parse(newText)
        }
        .onChange(of: isFocused) { _, focused in
            // Leaving the box tidies what was typed; invalid text empties it.
            if !focused { text = value.map(show) ?? "" }
        }
        .onChange(of: value) { _, newValue in
            if !isFocused { text = newValue.map(show) ?? "" }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isFocused {
                    Spacer()
                    Button(String(localized: "Done")) { isFocused = false }
                        .font(VPTextStyle.bodyStrong.font)
                        .tint(VPColor.honeyText)
                }
            }
        }
    }

    private func show(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...decimals)).grouping(.never))
    }
}

/// Honey when on, with a dark knob, as on 'Meals in your day'.
struct VPToggleStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: VPSpacing.s) {
                configuration.label
                Spacer(minLength: VPSpacing.xs)
                Capsule()
                    .fill(configuration.isOn ? VPColor.honey : VPColor.surfaceRaised)
                    .frame(width: 52, height: 32)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(configuration.isOn ? VPColor.onHoney : VPColor.inkMuted)
                            .frame(width: 24, height: 24)
                            .padding(4)
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isOn)
            }
            .frame(minHeight: VPSize.touchMin)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Energy, protein, carbs and fat next to each other, rounded for showing.
struct VPNutrientsRow: View {
    let nutrients: Nutrients

    var body: some View {
        HStack(alignment: .top, spacing: VPSpacing.xs) {
            column(String(localized: "Energy"), DisplayFormat.whole(nutrients.kcal), unit: nil)
            column(VPMacro.protein.title, DisplayFormat.whole(nutrients.protein), unit: "g")
            column(VPMacro.carbs.title, DisplayFormat.whole(nutrients.carbs), unit: "g")
            column(VPMacro.fat.title, DisplayFormat.whole(nutrients.fat), unit: "g")
        }
    }

    private func column(_ title: String, _ number: String, unit: String?) -> some View {
        VStack(alignment: .leading, spacing: VPSpacing.xxs) {
            Text(title).vpText(.small, color: VPColor.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(number).vpText(.metric)
                if let unit { Text(unit).vpText(.small, color: VPColor.inkMuted) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension FoodUnit {
    /// "150 g" or "200 ml", in the region of the device.
    func text(_ amount: Double) -> String {
        "\(DisplayFormat.amount(amount)) \(rawValue)"
    }
}

/// "312 kcal".
func vpKcal(_ value: Double) -> String {
    String(localized: "\(DisplayFormat.whole(value)) kcal")
}
