import Foundation

/// De live-verbinding met de server (PR-13): de server houdt een aanvraag open en stuurt een regel
/// zodra er voor dit account iets verandert.
public enum LiveUpdates {
    /// Wat er veranderde volgens één regel van de server ("profile", "quantivita", "vitaskate"),
    /// of nil voor een lege regel of een regel die alleen de verbinding wakker houdt.
    public static func event(in line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let what = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return what.isEmpty ? nil : what
    }

    /// Hoe lang te wachten voor een nieuwe poging: 2, 4, 8 … seconden, hooguit een minuut.
    public static func retryDelay(after failures: Int) -> Double {
        min(60, pow(2, Double(max(1, min(failures, 6)))))
    }
}
