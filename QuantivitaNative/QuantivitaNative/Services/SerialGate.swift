import Foundation

/// Runs async work one at a time, in arrival order. A caller that arrives while another
/// run is busy waits for it to finish and then runs its own work.
@MainActor
final class SerialGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<T>(_ work: () async -> T) async -> T {
        if busy {
            // The finishing run hands the gate straight to the first waiter (`busy` stays true).
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
        let result = await work()
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
        return result
    }
}
