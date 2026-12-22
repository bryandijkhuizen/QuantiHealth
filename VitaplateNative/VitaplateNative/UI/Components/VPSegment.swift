import SwiftUI

/// A row of choices with one chosen: meal, goal kind, portion presets.
/// `selection` can be `nil`, for example when a typed amount matches no preset.
struct VPSegment<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        var id: Value { value }
    }

    let options: [Option]
    @Binding var selection: Value?
    var label: String

    init(_ label: String, options: [Option], selection: Binding<Value?>) {
        self.label = label
        self.options = options
        self._selection = selection
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .vpText(.bodyStrong, color: isSelected ? VPColor.onHoney : VPColor.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, VPSpacing.xs)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            isSelected ? VPColor.honey : .clear,
                            in: RoundedRectangle(cornerRadius: VPRadius.segment, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

extension VPSegment {
    /// For a choice that always has a value.
    init(_ label: String, options: [Option], selection: Binding<Value>) {
        self.init(label, options: options, selection: Binding<Value?>(
            get: { selection.wrappedValue },
            set: { if let value = $0 { selection.wrappedValue = value } }
        ))
    }
}
