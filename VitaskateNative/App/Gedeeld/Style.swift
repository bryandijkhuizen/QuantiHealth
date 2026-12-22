import SwiftUI
import VitaskateKit

/// Kleuren uit design-tokens.json. Deze testversie is altijd donker.
extension Color {
    static let ground = Color(red: 11 / 255, green: 15 / 255, blue: 20 / 255)
    static let card = Color(red: 18 / 255, green: 24 / 255, blue: 33 / 255)
    static let muted = Color(red: 169 / 255, green: 179 / 255, blue: 193 / 255)
    static let raspberry = Color(red: 247 / 255, green: 129 / 255, blue: 159 / 255)
    static let good = Color(red: 94 / 255, green: 224 / 255, blue: 138 / 255)
    static let warn = Color(red: 255 / 255, green: 178 / 255, blue: 122 / 255)
}

enum Format {
    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    static func lap(_ s: Double) -> String {
        let tenths = Int((s * 10).rounded())
        return String(format: "%d:%02d,%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
    static func km(_ m: Double) -> String { (m / 1000).formatted(.number.precision(.fractionLength(2))) + " km" }
    static func speed(_ v: Double) -> String { (v * 3.6).formatted(.number.precision(.fractionLength(1))) }
}

extension Sport { var title: String { self == .ice ? "IJs" : "Skeeler" } }
extension Venue {
    var title: String {
        switch self { case .indoor: "Hal"; case .outdoor: "Buitenbaan"; case .tour: "Lang stuk" }
    }
}
extension HealthState {
    var title: String {
        switch self {
        case .saving: "Nog niet bevestigd"
        case .saved: "Opgeslagen"
        case .failed: "Niet gelukt"
        case .otherDevice: "De Watch bewaart deze training"
        }
    }
}
