import SwiftUI

enum QuantivitaAppearance {
    static func scheme(_ mode: String) -> ColorScheme? {
        switch mode { case "light": .light; case "dark": .dark; default: nil }
    }
}
