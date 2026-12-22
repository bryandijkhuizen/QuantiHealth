import SwiftUI
import VitaskateUI

/// De schermen van deze groep met de voorbeeldgegevens uit het ontwerp.
public enum CatalogB {
    public static var all: [CatalogEntry] {
        [
            CatalogEntry("05-Session-laps", SummaryScreen(.sample)),
            CatalogEntry("08-Session-long-stretch", TourSummaryScreen(.sample)),
            CatalogEntry("09-Sessions", SessionsScreen(.sample)),
            CatalogEntry("10-Progress", ProgressScreen(.sample)),
            CatalogEntry("13-Share", ShareScreen(.sample)),
            CatalogEntry("21-About-estimates", EstimateScreen(.sample)),
            CatalogEntry("27-No-laps-found", NoLapsScreen(.sample)),
            CatalogEntry("28-Very-short-session", ShortSessionScreen(.sample)),
            CatalogEntry("29-Session-recovered", RecoveredScreen(.sample)),
            CatalogEntry("30-Not-in-Apple-Health", HealthFailScreen(.sample)),
        ]
    }
}
