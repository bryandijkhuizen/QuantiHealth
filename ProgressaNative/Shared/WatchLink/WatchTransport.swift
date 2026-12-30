import Foundation
import WatchConnectivity

/// The line between the two devices. Tests use one without devices.
@MainActor
protocol WatchTransport: AnyObject {
    /// A message would arrive right now.
    var isReachable: Bool { get }
    /// On the phone: a watch with Progressa on it is paired.
    var isCounterpartInstalled: Bool { get }
    var onPacket: (WatchPacket, _ reply: ((WatchPacket) -> Void)?) -> Void { get set }
    var onChange: () -> Void { get set }

    /// Right away or not at all. `reply` gets nil when it did not arrive.
    func send(_ packet: WatchPacket, reply: ((WatchPacket?) -> Void)?)
    /// Later when it cannot be now, also after a restart.
    /// Returns false when it could not be handed over.
    @discardableResult func queue(_ packet: WatchPacket) -> Bool
    /// Replaces the one before it.
    func publish(_ packet: WatchPacket)
}

@MainActor
final class WatchConnectivityTransport: NSObject, WatchTransport {
    static let shared = WatchConnectivityTransport()

    var onPacket: (WatchPacket, ((WatchPacket) -> Void)?) -> Void = { _, _ in }
    var onChange: () -> Void = {}
    /// What could not be handed over before the connection was set up.
    private var waiting: WatchPacket?
    private static let key = "packet"

    private var session: WCSession? { WCSession.isSupported() ? .default : nil }

    func activate() {
        session?.delegate = self
        session?.activate()
    }

    private var isActivated: Bool { session?.activationState == .activated }
    var isReachable: Bool { isActivated && session?.isReachable == true }

    var isCounterpartInstalled: Bool {
        #if os(iOS)
        isActivated && session?.isPaired == true && session?.isWatchAppInstalled == true
        #else
        isActivated
        #endif
    }

    func send(_ packet: WatchPacket, reply: ((WatchPacket?) -> Void)?) {
        guard isReachable, let data = packet.data else { reply?(nil); return }
        guard let reply else { session?.sendMessageData(data, replyHandler: nil, errorHandler: { _ in }); return }
        session?.sendMessageData(data, replyHandler: { answer in
            Task { @MainActor in reply(WatchPacket(answer)) }
        }, errorHandler: { _ in Task { @MainActor in reply(nil) } })
    }

    func queue(_ packet: WatchPacket) -> Bool {
        guard isActivated, let data = packet.data else { return false }
        session?.transferUserInfo([Self.key: data])
        return true
    }

    func publish(_ packet: WatchPacket) {
        guard isActivated else { waiting = packet; return }
        guard isCounterpartInstalled, let data = packet.data else { return }
        try? session?.updateApplicationContext([Self.key: data])
    }

    private func receive(_ data: Data?, reply: ((Data) -> Void)? = nil) {
        guard let packet = data.flatMap(WatchPacket.init) else { reply?(Data()); return }
        onPacket(packet, reply.map { answer in { answer($0.data ?? Data()) } })
    }
}

extension WatchConnectivityTransport: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext["packet"] as? Data
        Task { @MainActor in
            if let waiting = self.waiting { self.waiting = nil; self.publish(waiting) }
            if context != nil { self.receive(context) }
            self.onChange()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) { Task { @MainActor in self.onChange() } }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context["packet"] as? Data
        Task { @MainActor in self.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let data = userInfo["packet"] as? Data
        Task { @MainActor in self.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) { Task { @MainActor in self.receive(data) } }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
        Task { @MainActor in self.receive(data, reply: replyHandler) }
    }

    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    /// Another watch was chosen.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in self.onChange() } }
    #endif
}
