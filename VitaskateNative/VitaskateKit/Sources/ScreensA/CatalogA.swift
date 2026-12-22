import SwiftUI
import VitaskateUI

/// De schermen van deze groep met de voorbeeldgegevens uit het ontwerp.
public enum CatalogA {
    public static var all: [CatalogEntry] { [
        CatalogEntry("02-New-session", SetupScreen(.sample)),
        CatalogEntry("03-Set-your-lap-line", LapLineScreen(.sample)),
        CatalogEntry("04-Counting-laps", LiveLapsScreen(.sample)),
        CatalogEntry("06-Check-your-laps", FixLapsScreen(.sample)),
        CatalogEntry("07-On-the-road", LiveTourScreen(.sample)),
        CatalogEntry("20-Intervals", LiveIntervalScreen(.sample)),
        CatalogEntry("24-Count-laps-yourself", ManualLapsScreen(.sample)),
        CatalogEntry("25-GPS-is-gone", GpsLostScreen(.sample)),
        CatalogEntry("26-Watch-is-gone", WatchLostScreen(.sample)),
    ] }
}
