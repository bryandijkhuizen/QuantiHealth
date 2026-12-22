import Foundation

/// Vergelijkt gevonden rondes met de werkelijkheid (transponder, video of tikken bij de lijn).
public struct Comparison: Sendable {
    public var referenceLaps: Int
    public var matched: Int
    public var missed: Int
    public var extra: Int
    /// Absoluut verschil per ronde in seconden.
    public var errors: [Double]
    /// Gemist en te veel tellen allebei als fout, zodat ze elkaar niet opheffen.
    public var countAccuracy: Double {
        referenceLaps == 0 ? 0 : max(0, 1 - Double(missed + extra) / Double(referenceLaps))
    }
    public var medianError: Double? { errors.median }

    /// Normen uit hoofdstuk 11.
    public func meetsNorm(indoor: Bool) -> Bool {
        guard let e = medianError else { return false }
        return countAccuracy >= (indoor ? 0.98 : 0.99) && e <= (indoor ? 1.0 : 0.5)
    }

    /// - Parameters:
    ///   - passages: tijdstippen waarop de lijn is gepasseerd, inclusief de start van ronde 1.
    ///   - sameClock: `false` bij losse rondetijden, waarvan de start in de opname onbekend is.
    ///
    /// In de hal meten we op een ander punt dan de rondelijn. Daarom zoeken we eerst één vaste
    /// verschuiving die het best past, en vergelijken dan ronde voor ronde.
    public init(laps: [Lap], passages: [Double], sameClock: Bool = true) {
        let ref = Array(passages.dropFirst())
        let found = laps.map(\.end)
        let durations = zip(passages.dropFirst(), passages).map { $0 - $1 }
        let typical = durations.median ?? 0
        let tolerance = 0.35 * typical

        var bestMap: [Int: Int] = [:]
        var bestResidual = Double.infinity
        for f in found {
            for r in ref {
                let shift = r - f
                if sameClock, abs(shift) > typical { continue }
                var map: [Int: Int] = [:]
                var residual = 0.0
                var next = 0
                for (i, x) in found.enumerated() {
                    while next < ref.count, ref[next] < x + shift - tolerance { next += 1 }
                    guard next < ref.count else { break }
                    var j = next
                    while j + 1 < ref.count, abs(ref[j + 1] - x - shift) < abs(ref[j] - x - shift) { j += 1 }
                    guard abs(ref[j] - x - shift) <= tolerance else { continue }
                    map[i] = j
                    residual += abs(ref[j] - x - shift)
                    next = j + 1
                }
                let mean = map.isEmpty ? .infinity : residual / Double(map.count)
                if map.count > bestMap.count || (map.count == bestMap.count && mean < bestResidual) {
                    bestMap = map; bestResidual = mean
                }
            }
        }
        referenceLaps = ref.count
        matched = bestMap.count
        missed = ref.count - matched
        extra = found.count - matched
        errors = laps.indices.compactMap { i in
            guard !laps[i].startIsUncertain, let j = bestMap[i], i > 0 else {
                // Buiten begint ronde 1 wel op de lijn en is dus te vergelijken.
                if i == 0, !laps[0].startIsUncertain, bestMap[0] == 0 { return abs(laps[0].duration - durations[0]) }
                return nil
            }
            guard bestMap[i - 1] == j - 1 else { return nil }
            return abs(laps[i].duration - durations[j])
        }
    }
}
