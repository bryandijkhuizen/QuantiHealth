import SwiftUI
import VitaskateUI

// Geen ontwerp: zelfde opbouw als Welcome, zelfde inhoud als "What's New" in Quantivita en Progressa.
public struct WhatsNewModel {
    public struct Item {
        /// SVG-pad van 24 bij 24, en de sleutels van titel en uitleg.
        public var icon: String, title: String, detail: String
        public init(icon: String, title: String, detail: String) { self.icon = icon; self.title = title; self.detail = detail }
    }
    public var version = "0.3.0"
    public var items: [Item] = []
    public init() {}
    public static var sample: WhatsNewModel {
        var m = WhatsNewModel()
        m.items = [
            Item(icon: "M12 12a4 4 0 1 0 0-8a4 4 0 0 0 0 8zM4 20c0-3.300 3.600-6 8-6s8 2.700 8 6", title: "Your profile",
                 detail: "Add your name, photo and measurements. Apple Health can fill them in for you."),
            Item(icon: "M3 17l6-6 4 4 8-9M15 6h6v6", title: "Speed in Apple Health",
                 detail: "Your average and top speed are now saved with each workout in Apple Health."),
        ]
        return m
    }
}

public struct WhatsNewScreen: View {
    let m: WhatsNewModel, done: () -> Void
    public init(_ model: WhatsNewModel, done: @escaping () -> Void = {}) { m = model; self.done = done }

    public var body: some View {
        Screen(gap: 24, padding: EdgeInsets(top: 48, leading: 20, bottom: 24, trailing: 20)) {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                T("What’s new in Vitaskate").grotesk(40, line: 44, em: -0.01).accessibilityAddTraits(.isHeader)
                V(L("Version %@", m.version)).sm().mut()
            }
            ForEach(m.items.indices, id: \.self) { i in
                let item = m.items[i]
                HStack(alignment: .top, spacing: 16) {
                    Icon(item.icon).foregroundStyle(.productText).frame(width: 44, height: 44)
                        .background(.raised, in: RoundedRectangle(cornerRadius: 12, style: .circular))
                    VStack(alignment: .leading, spacing: 4) {
                        T(item.title).inter(16, 600, line: 24)
                        T(item.detail).sm().mut()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        } footer: {
            Button(action: done) { T("OK") }.buttonStyle(.pri)
                .padding(EdgeInsets(top: 12, leading: 20, bottom: 24, trailing: 20))
        }
    }
}
