import XCTest
@testable import QuantivitaNative

@MainActor
final class SerialGateTests: XCTestCase {
    func testRunsNeverOverlapAndKeepArrivalOrder() async {
        let gate = SerialGate()
        var running = 0, maxRunning = 0
        var order: [Int] = []
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<5 {
                group.addTask { @MainActor in
                    await gate.run {
                        running += 1
                        maxRunning = max(maxRunning, running)
                        try? await Task.sleep(nanoseconds: 5_000_000)
                        order.append(index)
                        running -= 1
                    }
                }
                // Let this task reach the gate before the next one is added.
                await Task.yield()
            }
        }
        XCTAssertEqual(maxRunning, 1)
        XCTAssertEqual(order, [0, 1, 2, 3, 4])
    }

    func testReturnsEachCallersOwnResultAndIsFreeAfterwards() async {
        let gate = SerialGate()
        async let first = gate.run { 1 }
        async let second = gate.run { 2 }
        let results = await [first, second]
        XCTAssertEqual(results, [1, 2])
        let third = await gate.run { 3 }
        XCTAssertEqual(third, 3)
    }
}
