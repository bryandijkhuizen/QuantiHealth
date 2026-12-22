import SwiftUI
import VitaskateUI

/// De schermen van deze groep met de voorbeeldgegevens uit het ontwerp.
public enum CatalogC {
    public static var all: [CatalogEntry] {
        [
            CatalogEntry("11-Rinks-and-routes", RinksScreen(.sample)),
            CatalogEntry("12-Your-skates", GearScreen(.sample)),
            CatalogEntry("14-Welcome", WelcomeScreen(.sample)),
            CatalogEntry("15-Settings", SettingsScreen(.sample)),
            CatalogEntry("16-Skate-first-time", EmptyMainScreen(.sample)),
            CatalogEntry("17-Sessions-empty", EmptySessionsScreen(.sample)),
            CatalogEntry("18-Progress-empty", EmptyProgressScreen(.sample)),
            CatalogEntry("19-Rinks-empty", EmptyRinksScreen(.sample)),
            CatalogEntry("22-Location-is-off", NoLocationScreen(.sample)),
            CatalogEntry("23-Motion-is-off", NoMotionScreen(.sample)),
        ]
    }
}
