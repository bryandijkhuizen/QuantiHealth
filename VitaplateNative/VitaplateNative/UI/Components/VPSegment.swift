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
        // Equal widths when every title fits. With more choices than fit, the row scrolls sideways
        // instead of cutting titles short.
        ViewThatFits(in: .horizontal) {
            row(fills: true)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { row(fills: false) }
                    .onAppear { proxy.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { _, value in
                        withAnimation { proxy.scrollTo(value, anchor: .center) }
                    }
            }
        }
        .padding(4)
        .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func row(fills: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .vpText(.bodyStrong, color: isSelected ? VPColor.onHoney : VPColor.ink)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, fills ? VPSpacing.xs : VPSpacing.m)
                        .frame(maxWidth: fills ? .infinity : nil, minHeight: 40)
                        .background(
                            isSelected ? VPColor.honey : .clear,
                            in: RoundedRectangle(cornerRadius: VPRadius.segment, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .id(Optional(option.value))
            }
        }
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
