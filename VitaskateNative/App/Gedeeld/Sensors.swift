import CoreLocation
import CoreMotion
import VitaskateKit

/// Beweging en locatie, met tijden vanaf de start van de sessie.
final class Sensors: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    private let motion = CMMotionManager()
    private let location = CLLocationManager()
    private var coarse = false
    private let queue = OperationQueue()
    private var start = Date()
    private var emit: (@Sendable (Record) -> Void)?
    private var bootOffset: Double?
    private var lastMotion = -1.0
    private(set) var problem: String?

    override init() {
        super.init()
        queue.maxConcurrentOperationCount = 1
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = kCLDistanceFilterNone     // elk punt, anders toont Fitness de route soms niet (KO-22)
        location.activityType = .fitness
    }

    func askPermission() {
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
    }

    /// - Parameter useLocation: buiten altijd. Op de iPhone ook in de hal als er geen workoutsessie is:
    ///   dat houdt de app wakker in je zak. In een hal gebruiken we die punten verder niet.
    /// - Parameter coarse: alleen om wakker te blijven. Een grove plek kost weinig stroom.
    func begin(start: Date, useLocation: Bool, coarse: Bool = false, emit: @escaping @Sendable (Record) -> Void) {
        self.start = start
        self.emit = emit
        problem = nil
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 1 / 50
            // Zonder kompas: in een hal met staal is dat onbetrouwbaar.
            motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] m, _ in
                if let self, let m { self.handle(m) }
            }
        } else {
            problem = "Dit toestel geeft geen beweging door."
        }
        if useLocation {
            location.desiredAccuracy = coarse ? kCLLocationAccuracyKilometer : kCLLocationAccuracyBest
            self.coarse = coarse
            #if os(iOS)
            location.allowsBackgroundLocationUpdates = true
            location.pausesLocationUpdatesAutomatically = false
            #endif
            location.startUpdatingLocation()
            if [.denied, .restricted].contains(location.authorizationStatus) {
                problem = coarse ? "Locatie staat uit. Houd het scherm aan, anders stopt het tellen."
                                 : "Locatie staat uit. Tijd en beweging lopen door."
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        location.stopUpdatingLocation()
        queue.waitUntilAllOperationsAreFinished()
        emit = nil
    }

    private func handle(_ m: CMDeviceMotion) {
        // CoreMotion telt vanaf het opstarten van het toestel. Reken om naar de gewone klok.
        let now = Date().timeIntervalSince1970 - m.timestamp
        if bootOffset == nil || abs(now - bootOffset!) > 1 { bootOffset = now }
        let t = m.timestamp + bootOffset! - start.timeIntervalSince1970
        guard t >= 0, t > lastMotion else { return }
        lastMotion = t
        emit?(.motion(MotionSample(
            t: t,
            rotation: .init(m.rotationRate.x, m.rotationRate.y, m.rotationRate.z),
            gravity: .init(m.gravity.x, m.gravity.y, m.gravity.z),
            acceleration: .init(m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z))))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations {
            // In de hal alleen om wakker te blijven. Een plek tot op 150 m bewaren we wel: daarmee
            // weet de upload naar Strava bij welk gebouw de baan getekend moet worden. De telling gebruikt hem niet.
            if coarse, !(0...150).contains(l.horizontalAccuracy) { continue }
            let t = l.timestamp.timeIntervalSince(start)
            guard t >= 0 else { continue }      // een oud punt van voor de start
            emit?(.location(LocationSample(t: t, latitude: l.coordinate.latitude, longitude: l.coordinate.longitude,
                                           accuracy: l.horizontalAccuracy, speed: l.speed, course: l.course, altitude: l.altitude)))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied { problem = "Locatie staat uit. Tijd en beweging lopen door." }
    }
}
