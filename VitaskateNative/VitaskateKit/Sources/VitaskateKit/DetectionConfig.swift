import Foundation

/// Alle startwaarden uit hoofdstuk 5 op één plek. Pas ze aan na de test op het ijs.
public struct DetectionConfig: Sendable {
    public var lapLength: Double
    /// Een bocht is een aaneengesloten draaiing van minstens `minTurn` graden. Boven `maxTurn`
    /// knippen we. Hoofdstuk 5 stelt 150 voor als ondergrens, maar een arm die halverwege een
    /// zwaai naar de rug gaat, kan 50 graden schelen. Een ovaal heeft geen andere bochten van
    /// meer dan 110 graden, dus ruimer meten kost niets.
    public var minTurn = 110.0
    public var maxTurn = 210.0
    /// Sneller dan dit is geen ronde (km/u).
    public var maxSpeed = 55.0
    /// Langzamer dan dit herkennen we de bochten niet meer (m/s).
    public var minSpeed = 3.0
    /// Een ronde langer dan dit maal de mediaan krijgt het voorstel om te splitsen.
    public var splitFactor = 1.7
    /// Buiten: zoveel graden moet je sinds de vorige passage gedraaid zijn.
    public var minTurnBetweenPassages = 270.0
    /// GPS-punten met een grotere onzekerheid tellen niet mee (meter).
    public var maxLocationError = 25.0
    /// Hoogste zijwaartse versnelling in een bocht (m/s2).
    public var maxSideAcceleration = 9.0
    /// Zo lang stil is een pauze (s).
    public var minPause = 5.0
    /// Stil volgens GPS (m/s) en volgens de versnelling (g, effectieve waarde).
    public var stillSpeed = 0.7
    public var stillAcceleration = 0.04

    public init(lapLength: Double) { self.lapLength = max(50, lapLength) }

    public var minLapTime: Double { lapLength / (maxSpeed / 3.6) }

    // Filters schalen mee, zodat een baan van 50 m net zo werkt als een van 400 m (BA-3).
    func smoothingHalfWidth(bin: Double) -> Int { Int(min(0.5, max(0.1, 0.02 * minLapTime)) / bin) }
    /// Sneller draaien kan een lichaam op deze baan niet (graden/s). De bocht van een ovaal
    /// heeft een straal van ongeveer 7% van de lengte.
    var maxTurnRate: Double {
        let radius = 0.07 * lapLength
        return 1.1 * min(maxSpeed / 3.6 / radius, (maxSideAcceleration / radius).squareRoot()) * 180 / .pi
    }
    var turnHold: Double { min(2.5, max(0.3, 0.1 * minLapTime)) }
    var minTurnDuration: Double { 0.15 * minLapTime }
    var enterRate: Double { min(20, 1.6 * 360 * minSpeed / lapLength) }
    var exitRate: Double { 0.6 * enterRate }
    /// Halve breedte van de rondelijn (m). Ruim: de overkant valt af op rijrichting.
    var gateHalfWidth: Double { min(25, max(10, 0.06 * lapLength)) }
}
