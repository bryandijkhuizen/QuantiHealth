import SwiftUI

// MARK: Buttons

/// `pri`: accent fill, 52 high, radius 12.
struct PGPrimaryButtonStyle: ButtonStyle {
    @Environment(\.pgAccent) private var accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PGFont.text(16, .semibold))
            .foregroundStyle(PGColor.onAccent)
            .frame(maxWidth: .infinity, minHeight: PGMetrics.primaryButtonHeight)
            .padding(.horizontal, PGSpacing.lg)
            .background(accent.color, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// `sec`: raised surface, 44 high, radius 12. `tint` colors the label (e.g. an active like).
struct PGSecondaryButtonStyle: ButtonStyle {
    var tint: Color? = nil
    var fullWidth = false
    var role: ButtonRole? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PGFont.captionBold())
            .foregroundStyle(role == .destructive ? PGColor.danger : (tint ?? PGColor.ink))
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: PGMetrics.secondaryButtonHeight)
            .padding(.horizontal, PGSpacing.lg)
            .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// `rnd`: 44 pt round icon button on the raised surface.
struct PGRoundButtonStyle: ButtonStyle {
    var tint: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint ?? PGColor.ink)
            .frame(width: PGMetrics.minTouchTarget, height: PGMetrics.minTouchTarget)
            .background(PGColor.surfaceRaised, in: Circle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension ButtonStyle where Self == PGPrimaryButtonStyle {
    static var pgPrimary: PGPrimaryButtonStyle { PGPrimaryButtonStyle() }
}

extension ButtonStyle where Self == PGSecondaryButtonStyle {
    static var pgSecondary: PGSecondaryButtonStyle { PGSecondaryButtonStyle() }
}

extension ButtonStyle where Self == PGRoundButtonStyle {
    static var pgRound: PGRoundButtonStyle { PGRoundButtonStyle() }
}

// MARK: Surfaces

struct PGCard<Content: View>: View {
    var padding: CGFloat = PGSpacing.lg
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.md) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(PGColor.surface, in: RoundedRectangle(cornerRadius: PGRadius.card, style: .continuous))
    }
}

/// `lbl`: 12 pt uppercase label with wide tracking.
struct PGSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(PGFont.micro())
            .tracking(0.96)
            .foregroundStyle(PGColor.muted)
    }
}

/// `tag`: a small chip on the raised surface; `accent` makes it the Pro-style accent tint.
struct PGTag: View {
    let text: String
    var accent = false
    @Environment(\.pgAccent) private var accentPreset
    init(_ text: String, accent: Bool = false) { self.text = text; self.accent = accent }
    var body: some View {
        Text(text)
            .font(PGFont.micro())
            .padding(.horizontal, PGSpacing.sm).padding(.vertical, PGSpacing.xs)
            .foregroundStyle(accent ? accentPreset.text : PGColor.ink)
            .background(accent ? accentPreset.tint : PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.chip, style: .continuous))
            .lineLimit(1)
    }
}

/// A stat: muted label above a Space Grotesk number with a muted unit.
struct PGStat: View {
    let label: String
    let value: String
    var unit: String? = nil
    var size: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.xs) {
            Text(label).font(PGFont.caption()).foregroundStyle(PGColor.muted).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(PGFont.display(size)).foregroundStyle(PGColor.ink)
                if let unit { Text(unit).font(PGFont.captionBold()).foregroundStyle(PGColor.muted) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A banner in the accent tint (news, offline notices).
struct PGBanner: View {
    let title: String
    var message: String? = nil
    var systemImage: String? = nil
    @Environment(\.pgAccent) private var accent

    var body: some View {
        HStack(alignment: .top, spacing: PGSpacing.md) {
            if let systemImage { Image(systemName: systemImage).foregroundStyle(accent.text) }
            VStack(alignment: .leading, spacing: PGSpacing.xs) {
                Text(title).font(PGFont.headline())
                if let message { Text(message).font(PGFont.caption()) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(PGColor.ink)
        .padding(PGSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.tint, in: RoundedRectangle(cornerRadius: PGRadius.card, style: .continuous))
    }
}

/// Initials avatar (`av`) used when no photo is available.
struct PGInitials: View {
    let name: String
    var size: CGFloat = 44

    var body: some View {
        Text(initials)
            .font(PGFont.display(size * 0.36))
            .foregroundStyle(PGColor.ink)
            .frame(width: size, height: size)
            .background(PGColor.surfaceRaised, in: Circle())
    }

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

/// A − value + stepper field: 44 pt round buttons around a Space Grotesk number.
struct PGStepperField: View {
    let label: String
    @Binding var text: String
    var unit: String? = nil
    var step: Double = 1
    var keyboard: UIKeyboardType = .decimalPad

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            Text(label).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            HStack(spacing: PGSpacing.md) {
                Button { adjust(-step) } label: { Image(systemName: "minus") }
                    .buttonStyle(.pgRound).accessibilityLabel("Less")
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    TextField("0", text: $text)
                        .keyboardType(keyboard)
                        .multilineTextAlignment(.center)
                        .font(PGFont.display(32))
                        .foregroundStyle(PGColor.ink)
                        .accessibilityLabel(label)
                    if let unit { Text(unit).font(PGFont.captionBold()).foregroundStyle(PGColor.muted) }
                }
                .frame(maxWidth: .infinity)
                Button { adjust(step) } label: { Image(systemName: "plus") }
                    .buttonStyle(.pgRound).accessibilityLabel("More")
            }
        }
    }

    private func adjust(_ delta: Double) {
        let current = Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
        let next = max(0, current + delta)
        text = next.rounded() == next ? String(Int(next)) : String(format: "%.2f", next)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }
}

/// Label above an input field.
struct PGFieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(PGFont.captionBold()).foregroundStyle(PGColor.muted) }
}

/// A − value + stepper around a Double, for amounts that are not typed.
struct PGValueStepper: View {
    let label: String
    @Binding var value: Double
    var unit: String? = nil
    var step: Double = 1
    var range: ClosedRange<Double> = 0...10_000

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            Text(label).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            HStack(spacing: PGSpacing.md) {
                Button { value = max(range.lowerBound, value - step) } label: { Image(systemName: "minus") }
                    .buttonStyle(.pgRound).accessibilityLabel("Less").disabled(value - step < range.lowerBound)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value.formatted(.number.precision(.fractionLength(0...2)))).font(PGFont.display(32))
                    if let unit { Text(unit).font(PGFont.captionBold()).foregroundStyle(PGColor.muted) }
                }
                .foregroundStyle(PGColor.ink)
                .frame(maxWidth: .infinity)
                Button { value = min(range.upperBound, value + step) } label: { Image(systemName: "plus") }
                    .buttonStyle(.pgRound).accessibilityLabel("More")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(value.formatted()) \(unit ?? "")")
    }
}

/// A settings-style navigation row: icon tile, title, optional subtitle.
struct PGNavRow: View {
    let title: String
    var subtitle: String? = nil
    let systemImage: String
    var tint: Color? = nil
    @Environment(\.pgAccent) private var accent

    var body: some View {
        HStack(spacing: PGSpacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint ?? accent.text)
                .frame(width: 36, height: 36)
                .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                if let subtitle { Text(subtitle).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
            }
        }
        .padding(.vertical, 4)
    }
}

/// A selectable option row (radio style) used for themes, units and similar choices.
struct PGChoiceRow: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.pgAccent) private var accent

    var body: some View {
        Button(action: action) {
            HStack(spacing: PGSpacing.md) {
                if let systemImage {
                    Image(systemName: systemImage).frame(width: 24).foregroundStyle(isSelected ? accent.text : PGColor.muted)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                    if let subtitle { Text(subtitle).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22)).foregroundStyle(isSelected ? accent.text : PGColor.line)
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: Screen and list styling

/// A List on the ground color with every row on the card surface.
struct PGList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        List { Group { content }.pgRow() }.pgScreen()
    }
}

/// A Form on the ground color with every row on the card surface.
struct PGForm<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Form { Group { content }.pgRow() }.pgScreen()
    }
}

extension View {
    /// Ground background behind a List/Form/ScrollView.
    func pgScreen() -> some View {
        modifier(PGScreenModifier())
    }

    /// List rows on the card surface; apply to a row or a whole Section.
    func pgRow() -> some View {
        self
            .listRowBackground(PGColor.surface)
            .listRowSeparatorTint(PGColor.line)
    }

    /// A List row with no background, for cards laid out inside a List.
    func pgPlainRow() -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: PGSpacing.sm / 2, leading: PGSpacing.lg, bottom: PGSpacing.sm / 2, trailing: PGSpacing.lg))
    }

    /// The standard input look: raised surface, radius 12, 52 high.
    func pgInput() -> some View {
        self
            .font(PGFont.body())
            .padding(.horizontal, PGSpacing.lg)
            .frame(minHeight: 52)
            .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
    }

    /// Space Grotesk section header text inside a List.
    func pgHeader() -> some View {
        self.font(PGFont.micro()).tracking(0.96).foregroundStyle(PGColor.muted)
    }
}

// MARK: Tab bar

struct PGTabItem {
    let title: String
    let systemImage: String
    /// A dot on the icon: something new to see.
    var hasNews = false
}

/// The floating pill tab bar from the design (68 high, surface with a hairline border).
struct PGTabBar: View {
    let items: [PGTabItem]
    @Binding var selection: Int
    @Environment(\.pgAccent) private var accent

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                let selected = selection == index
                Button { selection = index } label: {
                    VStack(spacing: 4) {
                        Image(systemName: items[index].systemImage)
                            .font(.system(size: 20, weight: selected ? .semibold : .regular))
                            .overlay(alignment: .topTrailing) {
                                if items[index].hasNews { Circle().fill(accent.color).frame(width: 9, height: 9).offset(x: 4, y: -3) }
                            }
                        Text(items[index].title)
                            .font(PGFont.text(12, selected ? .semibold : .medium))
                    }
                    .foregroundStyle(selected ? accent.text : PGColor.muted)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                .accessibilityValue(items[index].hasNews ? "New" : "")
            }
        }
        .padding(.horizontal, PGSpacing.sm)
        .frame(height: PGMetrics.tabBarHeight)
        .background(PGColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(PGColor.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .padding(.horizontal, PGSpacing.lg)
    }
}

// MARK: Logo

/// The Progressa mark: ring, rising barbell and dot. Vectors in `ProgressaNative/Design/merk`.
struct PGLogoMark: View {
    var size: CGFloat = 56
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, canvasSize in
            let scale = canvasSize.height / 64
            let ground = scheme == .dark ? pgColor(0x0B0F14) : pgColor(0xE6E9E0)
            let accent = scheme == .dark ? pgColor(0xAFA3F3) : pgColor(0x55409F)
            let ink = scheme == .dark ? Color.white : pgColor(0x0B0F14)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
            let ring = Path(ellipseIn: CGRect(x: 7 * scale, y: 7 * scale, width: 50 * scale, height: 50 * scale))
            context.stroke(ring, with: .color(scheme == .dark ? accent : ink), lineWidth: 6.5 * scale)
            var bar = Path()
            bar.move(to: p(15, 49)); bar.addLine(to: p(49.7, 14.3))
            bar.move(to: p(16.8, 33.1)); bar.addLine(to: p(30.9, 47.2))
            bar.move(to: p(29.9, 20)); bar.addLine(to: p(44, 34.1))
            context.stroke(bar, with: .color(ground), style: StrokeStyle(lineWidth: 13 * scale, lineCap: .round, lineJoin: .round))
            context.stroke(bar, with: .color(ink), style: StrokeStyle(lineWidth: 6.5 * scale, lineCap: .round, lineJoin: .round))
            let dot = Path(ellipseIn: CGRect(x: 42.2 * scale, y: 6.8 * scale, width: 15 * scale, height: 15 * scale))
            context.fill(dot, with: .color(accent))
            context.stroke(dot, with: .color(ground), lineWidth: 4 * scale)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Mark plus "progressa" wordmark and the family line.
struct PGLogo: View {
    var body: some View {
        HStack(spacing: PGSpacing.md) {
            PGLogoMark(size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text("progressa").font(PGFont.display(32, weight: .bold)).tracking(-0.6).foregroundStyle(PGColor.ink)
                Text("a product by Quantivita").font(PGFont.text(13, .medium)).foregroundStyle(PGColor.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progressa, a product by Quantivita")
    }
}

/// Ground background plus room for the floating tab bar, when there is one.
private struct PGScreenModifier: ViewModifier {
    @Environment(\.pgTabBarInset) private var tabBarInset

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(PGColor.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if tabBarInset > 0 { Color.clear.frame(height: tabBarInset) }
            }
    }
}
