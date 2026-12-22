import Foundation

public struct Turn: Equatable, Sendable {
    /// Moment halverwege de bocht. Daar verandert de hoek het snelst, dus dit punt
    /// is het minst gevoelig voor ruis. Het einde van een bocht loopt geleidelijk uit.
    public var middle: Double
    public var end: Double
    /// Graden, positief is linksom.
    public var angle: Double
}

/// Vindt bochten in de draaisnelheid. Werkt meting voor meting, dus ook live,
/// met ongeveer 3 seconden vertraging. De tijdstippen zelf zijn daarvoor gecorrigeerd.
///
/// Stappen, elk op vakjes van 0,05 s:
/// 1. Middel over precies één armzwaai. Heen en terug heffen elkaar dan op.
/// 2. Gooi weg wat een lichaam op deze baan niet kan draaien, zoals een arm die naar
///    de rug gaat, en vul dat stuk met de mediaan van de omgeving.
/// 3. Strijk licht glad en knip in bochten.
public struct TurnDetector {
    private let c: DetectionConfig
    private static let bin = 0.05
    private static let reach = 20          // 1,0 s: halve breedte van stap 2 en langste halve zwaai

    private var binIndex: Int?
    private var binSum = 0.0, binCount = 0
    private var origin = 0
    private var raw: [Double] = []
    private var mean: [Double] = []
    private var clean: [Double] = []
    private var halfSwing = 11             // vakjes; begint op ruim een halve seconde
    private var smoothed = 0

    /// Totale gefilterde draaiing sinds de start (graden, positief is linksom).
    public private(set) var heading = 0.0

    private var path: [(t: Double, angle: Double)] = []
    private var direction = 0.0
    private var quietSince: Double?

    public init(config: DetectionConfig) { c = config }

    public mutating func add(t: Double, yawRate: Double) -> [Turn] {
        let i = Int((t / Self.bin).rounded(.down))
        guard let current = binIndex else {
            origin = i; binIndex = i; binSum = yawRate; binCount = 1
            return []
        }
        if i <= current {
            binSum += yawRate; binCount += 1
            return []
        }
        var found: [Turn] = []
        if Double(i - current) * Self.bin > 1 {
            // Meer dan een seconde geen metingen: niets verzinnen, opnieuw beginnen.
            raw = []; mean = []; clean = []; smoothed = 0
            path = []; quietSince = nil; origin = i
        } else {
            let value = binSum / Double(binCount)
            for _ in current..<i { found += step(value) }
        }
        binIndex = i; binSum = yawRate; binCount = 1
        return found
    }

    private mutating func step(_ value: Double) -> [Turn] {
        raw.append(value)
        let reach = Self.reach
        if raw.count % 20 == 0 { updateSwing() }

        let k = raw.count - 1 - reach
        guard k >= 0 else { return [] }
        let window = raw[max(0, k - halfSwing)...(k + halfSwing)]
        mean.append(window.reduce(0, +) / Double(window.count))

        let m = mean.count - 1 - reach
        guard m >= 0 else { return [] }
        func plausible(_ j: Int) -> Bool { abs(mean[j]) <= c.maxTurnRate }
        // Ook de flanken van een uitschieter horen er niet bij.
        if (max(0, m - 8)...(m + 8)).allSatisfy(plausible) {
            clean.append(mean[m])
        } else {
            let near = (max(0, m - reach)...(m + reach)).filter { j in
                (max(0, j - 8)...min(mean.count - 1, j + 8)).allSatisfy(plausible)
            }.map { mean[$0] }
            clean.append(near.median ?? clean.last ?? 0)
        }

        let h = c.smoothingHalfWidth(bin: Self.bin)
        let q = clean.count - 1 - h
        guard q >= 0 else { return [] }
        let part = clean[max(0, q - h)...(q + h)]
        return track(time: (Double(origin + q) + 0.5) * Self.bin, rate: part.reduce(0, +) / Double(part.count))
    }

    /// Zoekt het ritme van de armzwaai in de laatste 8 seconden (autocorrelatie).
    private mutating func updateSwing() {
        let x = Array(raw.suffix(160))
        guard x.count == 160 else { return }
        let avg = x.reduce(0, +) / 160
        let d = x.map { $0 - avg }
        let power = d.reduce(0) { $0 + $1 * $1 } / 160
        guard power > 400 else { return }   // minder dan 20 graden/s: geen zwaai om te volgen
        let scores = (12...40).map { lag -> Double in
            var sum = 0.0
            for i in lag..<160 { sum += d[i] * d[i - lag] }
            return sum / Double(160 - lag) / power
        }
        // Kortste herhaling die bijna de beste is, anders kiezen we soms twee slagen.
        guard let best = scores.max(), best > 0.4 else { return }
        for i in 1..<(scores.count - 1)
        where scores[i] >= 0.85 * best && scores[i] >= scores[i - 1] && scores[i] >= scores[i + 1] {
            halfSwing = (i + 12) / 2
            return
        }
    }

    private mutating func track(time: Double, rate: Double) -> [Turn] {
        heading += rate * Self.bin
        if path.isEmpty {
            guard abs(rate) >= c.enterRate else { return [] }
            direction = rate > 0 ? 1 : -1
            path = [(time - Self.bin, 0)]
            quietSince = nil
        }
        path.append((time, path[path.count - 1].angle + rate * direction * Self.bin))

        var found: [Turn] = []
        // Op een kleine, ronde baan is er geen recht stuk: knip dan elke 180 graden.
        if path[path.count - 1].angle > c.maxTurn {
            let cut = crossing(180)
            if let turn = makeTurn(angle: 180, end: cut) { found.append(turn) }
            path = [(cut, 0)] + path.filter { $0.t > cut }.map { ($0.t, $0.angle - 180) }
        }
        if rate * direction < c.exitRate {
            let since = quietSince ?? time
            quietSince = since
            if time - since >= c.turnHold {
                let angle = path[path.count - 1].angle
                if angle >= c.minTurn, let turn = makeTurn(angle: angle, end: since) { found.append(turn) }
                path = []
                quietSince = nil
            }
        } else {
            quietSince = nil
        }
        return found
    }

    private func makeTurn(angle: Double, end: Double) -> Turn? {
        guard end - path[0].t >= c.minTurnDuration else { return nil }
        return Turn(middle: crossing(angle / 2), end: end, angle: angle * direction)
    }

    private func crossing(_ angle: Double) -> Double {
        guard let i = path.firstIndex(where: { $0.angle >= angle }), i > 0 else { return path[0].t }
        let a = path[i - 1], b = path[i]
        return a.t + (b.t - a.t) * (angle - a.angle) / (b.angle - a.angle)
    }
}
