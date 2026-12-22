import SwiftUI

enum ProgressaThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var subtitle: String {
        switch self { case .system: "Follows your iPhone"; case .light: "Always light"; case .dark: "Always dark" }
    }
    var icon: String {
        switch self { case .system: "circle.lefthalf.filled"; case .light: "sun.max.fill"; case .dark: "moon.stars.fill" }
    }
    var colorScheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

/// Accent presets from the Progressa huisstijl. `color` is the fill (primary buttons, selection,
/// chart marks) and is the same in both themes; `text` is the accent as text or icon, darker in
/// light mode for contrast.
struct ProgressaAccent: Identifiable, Hashable {
    let id: String
    let title: String
    let fill: UInt32
    let lightText: UInt32

    var color: Color { pgColor(fill) }
    var text: Color { pgAdaptiveColor(light: lightText, dark: fill) }
    var tint: Color { pgAdaptiveColor(light: lightText, lightOpacity: 0.16, dark: fill, darkOpacity: 0.16) }

    static let presets = [
        ProgressaAccent(id: "purple", title: "Purple", fill: 0xAFA3F3, lightText: 0x55409F),
        ProgressaAccent(id: "blue", title: "Blue", fill: 0x7FB2FF, lightText: 0x1D4ED8),
        ProgressaAccent(id: "teal", title: "Teal", fill: 0x6FD6CB, lightText: 0x0F766E),
        ProgressaAccent(id: "green", title: "Green", fill: 0x7FD99A, lightText: 0x166534),
        ProgressaAccent(id: "orange", title: "Orange", fill: 0xF2A66B, lightText: 0xA0480C),
        ProgressaAccent(id: "pink", title: "Pink", fill: 0xF29BC2, lightText: 0x9D174D),
        ProgressaAccent(id: "red", title: "Red", fill: 0xF28B8B, lightText: 0xB42318),
    ]

    static func preset(for id: String) -> ProgressaAccent { presets.first(where: { $0.id == id }) ?? presets[0] }
    static func color(for id: String) -> Color { preset(for: id).color }
}
