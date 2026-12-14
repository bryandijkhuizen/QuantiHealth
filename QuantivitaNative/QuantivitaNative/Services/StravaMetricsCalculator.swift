import Foundation

/// Pure, unit-testable math over a `StravaEnrichment` — same split as OutdoorActivityMetrics
/// and WorkoutFidelity, so these run without a network call or HKHealthStore. Normalized
/// Power, best powers, decoupling and Strava's own zone distribution are computed once on
/// the server (StravaEnrichmentService there) and cached; only Intensity Factor and TSS need
/// the device's own FTP (TrainingSettingsStore), so those stay client-side.
enum StravaMetricsCalculator {
    /// `durationSeconds` should be the activity's moving time, not elapsed time, so a long
    /// pause doesn't inflate TSS the way it would from wall-clock elapsed time.
    static func intensityFactor(normalizedPowerWatts: Double?, ftpWatts: Double?) -> Double? {
        guard let normalizedPowerWatts, normalizedPowerWatts > 0, let ftpWatts, ftpWatts > 0 else { return nil }
        return normalizedPowerWatts / ftpWatts
    }

    static func trainingStressScore(normalizedPowerWatts: Double?, ftpWatts: Double?, durationSeconds: Double?) -> Double? {
        guard let normalizedPowerWatts, normalizedPowerWatts > 0,
              let ftpWatts, ftpWatts > 0,
              let durationSeconds, durationSeconds > 0 else { return nil }
        let intensityFactor = normalizedPowerWatts / ftpWatts
        return (durationSeconds * normalizedPowerWatts * intensityFactor) / (ftpWatts * 3600) * 100
    }

    /// The FTP to use for IF/TSS: the user's own Quantivita setting first, falling back to
    /// Strava's FTP (from GET /integrations/strava/athlete) when Quantivita has none set yet.
    static func effectiveFTPWatts(quantivitaFTPWatts: Double?, stravaFTPWatts: Double?) -> Double? {
        if let quantivitaFTPWatts, quantivitaFTPWatts > 0 { return quantivitaFTPWatts }
        if let stravaFTPWatts, stravaFTPWatts > 0 { return stravaFTPWatts }
        return nil
    }

    /// Minutes in each of the standard 5 power zones (Z1 <55% FTP, Z2 55–75%, Z3 75–90%,
    /// Z4 90–105%, Z5 105%+ — Coggan's classic bounds), used only when Strava's own
    /// `/zones` distribution came back empty. Mirrors OutdoorActivityMetrics.heartRateZoneMinutes'
    /// duration-weighting for unevenly-spaced samples.
    static func powerZoneMinutes(watts: [Double], timeSeconds: [Double], ftpWatts: Double) -> [Int: Double] {
        guard ftpWatts > 0, watts.count == timeSeconds.count, watts.count > 1 else { return [:] }
        let upperBoundsFraction: [Double] = [0.55, 0.75, 0.90, 1.05]
        var minutesByZone: [Int: Double] = [:]
        for i in 1..<watts.count {
            let dt = (timeSeconds[i] - timeSeconds[i - 1]) / 60
            guard dt > 0 else { continue }
            let fraction = watts[i] / ftpWatts
            let zone = (upperBoundsFraction.firstIndex { fraction <= $0 } ?? upperBoundsFraction.count) + 1
            minutesByZone[zone, default: 0] += dt
        }
        return minutesByZone
    }
}
