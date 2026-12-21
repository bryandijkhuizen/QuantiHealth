import SwiftUI

struct RDTabItem {
    let title: String
    let systemImage: String
}

/// Floating pill tab bar from the mockups (Main: 5 items, TrainingToday: 4 items).
/// A decorative overlay for Fase 1's preview; Fase 2 decides whether the real app shell
/// drives navigation through this directly or layers it over a plain SwiftUI TabView.
struct RDTabBar: View {
    let items: [RDTabItem]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                Button { selection = index } label: {
                    VStack(spacing: 3) {
                        Image(systemName: items[index].systemImage)
                            .font(.system(size: 20, weight: selection == index ? .semibold : .regular))
                        Text(items[index].title)
                            .font(RDFont.text(12, selection == index ? .semibold : .regular))
                    }
                    .foregroundStyle(selection == index ? RDColor.primaryText : RDColor.muted)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: RDMetrics.tabBarHeight)
        .background(RDColor.hudPanel)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: RDMetrics.tabBarHeight / 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: RDMetrics.tabBarHeight / 2, style: .continuous).strokeBorder(RDColor.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: RDMetrics.tabBarHeight / 2, style: .continuous))
        .shadow(color: .black.opacity(0.24), radius: 16, y: 8)
    }
}
