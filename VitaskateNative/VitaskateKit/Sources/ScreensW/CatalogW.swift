import SwiftUI
import VitaskateUI

/// De schermen van deze groep met de voorbeeldgegevens uit het ontwerp.
/// `WatchChrome` tekent de klok van het horloge erbij, zoals in de afbeeldingen van het ontwerp.
public enum CatalogW {
    public static var all: [CatalogEntry] {
        [
            CatalogEntry("W1-Start", folder: "watch", WatchChrome(clock: "20:04") { WatchStartScreen(.sample) }),
            CatalogEntry("W2-Laps", folder: "watch", WatchChrome(clock: "20:14") { WatchLapScreen(.sample) }),
            CatalogEntry("W3-Lap-done", folder: "watch", WatchLapDoneScreen(.sample)),
            CatalogEntry("W4-Controls", folder: "watch", WatchChrome(clock: "20:23") { WatchControlsScreen(.sample) }),
            CatalogEntry("W5-Long-stretch", folder: "watch", WatchChrome(clock: "10:59") { WatchTourScreen(.sample) }),
            CatalogEntry("W6-Saved", folder: "watch", WatchChrome(clock: "20:26") { WatchSavedScreen(.sample) }),
            CatalogEntry("W7-Interval", folder: "watch", WatchChrome(clock: "20:21", pink: true) { WatchIntervalScreen(.sample) }),
            CatalogEntry("W8-No-GPS", folder: "watch", WatchChrome(clock: "10:41") { WatchNoGpsScreen(.sample) }),
            CatalogEntry("W9-Waiting-for-iPhone", folder: "watch", WatchChrome(clock: "20:26") { WatchWaitingScreen(.sample) }),
        ]
    }
}
