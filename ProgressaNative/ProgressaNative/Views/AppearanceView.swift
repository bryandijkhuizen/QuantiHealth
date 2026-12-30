import SwiftUI

struct ProgressaAppearanceView: View {
    @StateObject private var ad = AdSlot(.appearance)
    @AppStorage("progressa.theme") private var theme = ProgressaThemeMode.system.rawValue
    @AppStorage("progressa.accent") private var accent = ProgressaAccent.presets[0].id

    var body: some View {
        PGList {
            Section {
                ForEach(ProgressaThemeMode.allCases) { option in
                    PGChoiceRow(
                        title: option.title, subtitle: option.subtitle, systemImage: option.icon,
                        isSelected: theme == option.rawValue
                    ) { theme = option.rawValue }
                }
            } header: { Text("Theme").pgHeader() }
            AdSection(slot: ad)
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: PGSpacing.md)], spacing: PGSpacing.lg) {
                    ForEach(ProgressaAccent.presets) { option in
                        let selected = accent == option.id
                        Button { accent = option.id } label: {
                            VStack(spacing: PGSpacing.sm) {
                                ZStack {
                                    Circle().fill(option.color).frame(width: 48, height: 48)
                                    if selected {
                                        Circle().strokeBorder(PGColor.ink, lineWidth: 2).frame(width: 58, height: 58)
                                        Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)).foregroundStyle(PGColor.onAccent)
                                    }
                                }
                                .frame(width: 58, height: 58)
                                Text(option.title).font(PGFont.captionBold()).foregroundStyle(selected ? PGColor.ink : PGColor.muted)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, PGSpacing.md)
            } header: { Text("Accent colour").pgHeader() } footer: {
                Text("Used for buttons, icons, charts and selected tabs.").foregroundStyle(PGColor.muted)
            }
        }
        .navigationTitle("Appearance")
        .loadsAd(ad)
        .onChange(of: accent) { PGAppearance.apply(accent: ProgressaAccent.preset(for: $0)) }
    }
}
