import Foundation
import VitaskateKit
import WatchConnectivity

/// Stuurt opnames van de Watch naar de iPhone. De Watch houdt zijn kopie tot de iPhone
/// heeft bevestigd dat het bestand compleet is aangekomen.
final class WatchLink: NSObject, ObservableObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()
    @Published private(set) var waiting = 0
    @Published private(set) var received = 0
    @Published private(set) var watchAppInstalled = false

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        #if os(watchOS)
        Task { @MainActor in self.sendAll() }
        #else
        update(s)
        #endif
    }

    #if os(watchOS)
    /// De baan die op de iPhone gekozen is, zodat de Watch dezelfde lengte gebruikt.
    func session(_ s: WCSession, didReceiveApplicationContext c: [String: Any]) {
        let d = UserDefaults.standard
        for key in ["sport", "venue", "place"] { if let v = c[key] as? String { d.set(v, forKey: key) } }
        if let v = c["lapLength"] as? Double { d.set(Int(v), forKey: "lapLength") }
    }

    @MainActor func send(_ url: URL) {
        let s = WCSession.default
        if s.activationState == .activated, s.isCompanionAppInstalled,
           !s.outstandingFileTransfers.contains(where: { $0.file.fileURL.lastPathComponent == url.lastPathComponent }) {
            s.transferFile(url, metadata: ["name": url.lastPathComponent])
        }
        count()
    }

    /// Alles wat nog op de Watch staat, behalve een sessie die nog loopt.
    @MainActor func sendAll() {
        for url in SessionStore.files() where url.lastPathComponent != SessionStore.active?.lastPathComponent
            && !Self.isAcknowledged(url) { send(url) }
        count()
    }

    @MainActor private func count() { waiting = SessionStore.files().filter { !Self.isAcknowledged($0) }.count }

    static func isAcknowledged(_ url: URL) -> Bool { UserDefaults.standard.bool(forKey: "ack." + url.lastPathComponent) }

    func session(_ s: WCSession, didReceiveUserInfo info: [String: Any]) {
        guard let name = info["received"] as? String, let bytes = info["bytes"] as? Int else { return }
        Task { @MainActor in
            let url = SessionStore.folder.appending(path: name)
            guard name == url.lastPathComponent,
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == bytes else { return }
            UserDefaults.standard.set(true, forKey: "ack." + name)
            // Pas weg als ook de training is opgeslagen: opnieuw proberen heeft het bestand nodig.
            if let h = try? RecordingFile.readHeader(url), SessionStore.health(h.id) == .saved { try? SessionStore.delete(url) }
            self.count()
        }
    }
    #else
    /// Laat de Watch weten welke baan gekozen is.
    func propose(sport: Sport, venue: Venue, lapLength: Double, place: String?) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(
            ["sport": sport.rawValue, "venue": venue.rawValue, "lapLength": lapLength, "place": place ?? ""])
    }

    func session(_ s: WCSession, didReceive file: WCSessionFile) {
        // Het systeem ruimt het bestand op zodra deze functie klaar is, dus meteen kopiëren.
        guard let name = file.metadata?["name"] as? String, !name.contains("/"),
              (try? RecordingFile.readHeader(file.fileURL)) != nil,
              let data = try? Data(contentsOf: file.fileURL) else { return }
        do {
            try data.write(to: SessionStore.folder.appending(path: name), options: .atomic)
            s.transferUserInfo(["received": name, "bytes": data.count])
            DispatchQueue.main.async { self.received += 1 }
        } catch { }     // geen bevestiging: de Watch houdt zijn kopie en stuurt opnieuw
    }

    private func update(_ s: WCSession) {
        let installed = s.isPaired && s.isWatchAppInstalled
        DispatchQueue.main.async { self.watchAppInstalled = installed }
    }
    func sessionWatchStateDidChange(_ s: WCSession) { update(s) }
    func sessionDidBecomeInactive(_ s: WCSession) {}
    func sessionDidDeactivate(_ s: WCSession) { s.activate() }
    #endif
}
