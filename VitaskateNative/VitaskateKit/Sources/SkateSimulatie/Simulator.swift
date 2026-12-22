import Foundation
import VitaskateKit

/// Herhaalbare willekeur, zodat een test altijd dezelfde sessie krijgt.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func gauss() -> Double {
        let u = Double.random(in: 1e-12..<1, using: &self), v = Double.random(in: 0..<1, using: &self)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

/// Maakt sessies na op een ovale baan. Dit bewijst alleen dat de rekenregels kloppen.
/// Hoe een echte pols beweegt, moet de meetproef op het ijs uitwijzen.
public struct SkateSimulator {
    public var venue = Venue.indoor
    public var lapLength = 400.0
    public var laps = 25
    public var speed = 8.5
    public var clockwise = false
    /// Graden/s om de verticale as door de armzwaai. 0 is iPhone in de achterzak.
    public var armSwing = 150.0
    /// Af en toe een arm op de rug en weer los.
    public var armOnBack = true
    /// Sta 40 s stil na zoveel rondes.
    public var pauseAfterLap: Int?
    /// Keer op de plek om, rijd 60 m terug en keer weer, na zoveel rondes.
    public var turnAroundAfterLap: Int?
    /// Drijf van de gyroscoop in graden/s.
    public var gyroBias = 0.3
    public var gpsNoise = 2.5
    public var seed: UInt64 = 1

    public init() {}

    public struct Output {
        public var recording: Recording
        /// Echte passages van de lijn, inclusief de start.
        public var passages: [Double]
    }

    public func run() -> Output {
        var rng = SeededRandom(state: seed)
        let hz = 50.0, dt = 1 / hz
        // Twee bochten van samen 44% van de lengte, zoals ongeveer op een 400-meterbaan.
        let arc = 0.22 * lapLength, straight = 0.28 * lapLength, radius = arc / .pi
        let turnSign = clockwise ? -1.0 : 1.0
        let gravity = Vector3(0.36, -0.48, -0.8)

        var r = Recording(header: .init(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                                        start: Date(timeIntervalSince1970: 1_798_000_000), sport: .ice, venue: venue,
                                        lapLength: lapLength, source: .simulation, device: "Simulatie"))
        var passages: [Double] = []
        var t = 0.0, s = -0.05 * lapLength,  // start vlak voor de lijn
             lap = 0, v = 0.0, target = speed
        var heading = 0.0, x = 0.0, y = 0.0          // heading: graden linksom vanaf oost
        var driftX = 0.0, driftY = 0.0, nextGPS = 0.0
        var pauseLeft = 0.0, plan: [(kind: Int, left: Double)] = []
        var arm: (left: Double, rate: Double)?, armBack = false, nextArm = 12.0
        var finished: Double?

        // 20 s stilstaan voor de start en na afloop.
        pauseLeft = 20
        while finished == nil || t < finished! + 20 {
            if pauseLeft > 0 { pauseLeft -= dt }
            let resting = pauseLeft > 0 || finished != nil
            var yaw = 0.0
            var advancing = true
            if let step = plan.first {           // 0: omkeren, 1: stuk terugrijden
                advancing = false
                if step.kind == 0 { yaw = 180 / 1.2; v = 1 } else { v = 4 }
                plan[0].left -= dt
                if plan[0].left <= 0 { plan.removeFirst() }
            } else {
                v += max(-3 * dt, min(1.5 * dt, (resting ? 0 : target) - v))
                if resting { v = max(0, v - 2 * dt) }
            }
            if advancing {
                s += v * dt
                if s >= 0, passages.isEmpty { passages.append(t) }
                let p = max(0, s).truncatingRemainder(dividingBy: lapLength)
                // Lijn midden op het rechte stuk.
                let inTurn = (p > straight / 2 && p < straight / 2 + arc)
                    || (p > 1.5 * straight + arc && p < 1.5 * straight + 2 * arc)
                if inTurn { yaw = turnSign * v / radius * 180 / .pi }
                if Int(s / lapLength) > lap {
                    lap += 1
                    passages.append(t)
                    target = speed * (1 + 0.04 * rng.gauss())
                    if lap == laps { finished = t }
                    if lap == pauseAfterLap { pauseLeft = 40 }
                    if lap == turnAroundAfterLap { plan = [(0, 1.2), (1, 15), (0, 1.2), (1, 15)] }
                }
            }
            heading += yaw * dt
            x += v * cos(heading * .pi / 180) * dt
            y += v * sin(heading * .pi / 180) * dt

            // Pols: zwaai rond nul, plus af en toe een snelle draai naar de rug of terug.
            var wrist = 0.0
            if v > 1, armSwing > 0 {
                if !armBack { wrist += armSwing * sin(2 * .pi * 0.85 * t) }
                if armOnBack, t > nextArm {
                    armBack.toggle()
                    arm = (0.7, (armBack ? 1 : -1) * 130 / 0.7)
                    nextArm = t + Double.random(in: 8..<40, using: &rng)
                }
            }
            if let a = arm { wrist += a.rate; arm = a.left > dt ? (a.left - dt, a.rate) : nil }

            let up = (yaw + wrist + gyroBias + 4 * rng.gauss()) * .pi / 180
            // Draaiing om een horizontale as hoort niet mee te tellen.
            let side = v > 1 ? armSwing * cos(2 * .pi * 0.85 * t) * .pi / 180 : 0
            let rotation = Vector3(-gravity.x * up + 0.8 * side, -gravity.y * up + 0.6 * side, -gravity.z * up)
            let push = v > 1 ? 0.25 * sin(2 * .pi * 0.85 * t) : 0
            r.motion.append(.init(t: t, rotation: rotation, gravity: gravity,
                                  acceleration: .init(push + 0.01 * rng.gauss(), 0.01 * rng.gauss(), 0.01 * rng.gauss())))

            if venue != .indoor, t >= nextGPS {
                nextGPS += 1
                // Fout die langzaam wegdrijft, plus kleine ruis per punt.
                let k = exp(-1 / 20.0), q = gpsNoise * (1 - k * k).squareRoot()
                driftX = driftX * k + q * rng.gauss(); driftY = driftY * k + q * rng.gauss()
                let px = x + driftX + 0.3 * rng.gauss(), py = y + driftY + 0.3 * rng.gauss()
                let course = (90 - heading).truncatingRemainder(dividingBy: 360)
                r.locations.append(.init(t: t, latitude: 52.0 + py / 111_194.93,
                                         longitude: 5.0 + px / (111_194.93 * cos(52 * .pi / 180)), accuracy: 5,
                                         speed: max(0, v + 0.15 * rng.gauss()),
                                         course: v > 0.5 ? (course < 0 ? course + 360 : course) : -1, altitude: 3))
            }
            t += dt
        }
        r.end = t
        // De schaatser tikt bij de eerste passage, zoals in de handleiding.
        r.markers = [passages[0]]
        return Output(recording: r, passages: passages)
    }

    /// Lang stuk met flauwe bochten, één stop en desgewenst een gat in GPS.
    public static func tour(kilometers: Double, speed: Double = 7, stop: Bool = true, gpsGap: Bool = false,
                            seed: UInt64 = 1) -> (recording: Recording, distance: Double, movingTime: Double) {
        var rng = SeededRandom(state: seed)
        var r = Recording(header: .init(start: Date(timeIntervalSince1970: 1_798_000_000), sport: .inline, venue: .tour,
                                        lapLength: 0, source: .simulation, device: "Simulatie"))
        var x = 0.0, y = 0.0, d = 0.0, moving = 0.0, t = 0.0, ex = 0.0, ey = 0.0, stopLeft = stop ? 90.0 : 0
        let total = kilometers * 1000
        while d < total {
            let resting = d > total / 2 && stopLeft > 0
            let v = resting ? 0 : speed + 0.8 * sin(t / 40)
            if resting { stopLeft -= 1 } else { moving += 1 }
            let h = 0.9 * sin(d / 700)
            x += v * cos(h); y += v * sin(h); d += v; t += 1
            let k = exp(-1 / 20.0), q = 2.5 * (1 - k * k).squareRoot()
            ex = ex * k + q * rng.gauss(); ey = ey * k + q * rng.gauss()
            if gpsGap, t > 300, t < 340 { continue }
            r.locations.append(.init(t: t, latitude: 52 + (y + ey + 0.3 * rng.gauss()) / 111_194.93,
                                     longitude: 5 + (x + ex + 0.3 * rng.gauss()) / (111_194.93 * cos(52 * .pi / 180)),
                                     accuracy: 5, speed: max(0, v + 0.15 * rng.gauss()), course: 0, altitude: 2))
        }
        r.end = t
        return (r, d, moving)
    }
}
