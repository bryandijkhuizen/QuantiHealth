import Foundation

/// Calm down's guided breathing cycle (docs/design/mind/PROMPT.md §4): in for 4s, hold for
/// 4s, out for 6s, repeating. Pure function of elapsed time so it's unit-testable without a
/// running Timer, and so the iPhone and Watch (which each run their own local timer) stay in
/// lockstep as long as both measure from the same session start date.
enum MindBreathingPhase: Equatable {
    case inhale
    case hold
    case exhale

    var instruction: String {
        switch self {
        case .inhale: return "Breathe in"
        case .hold: return "Hold"
        case .exhale: return "Breathe out"
        }
    }
}

struct MindBreathingState: Equatable {
    let phase: MindBreathingPhase
    /// Whole seconds left in the current phase, for the "3" countdown under "Breathe in".
    let secondsRemainingInPhase: Int
    /// 0...1 progress through the current phase — drives the circle's grow/shrink animation.
    let phaseProgress: Double
    /// Full in→hold→out cycles completed so far ("Breaths: 11" on screen 40).
    let completedBreaths: Int
}

enum MindBreathingCalculator {
    static let inhaleSeconds: TimeInterval = 4
    static let holdSeconds: TimeInterval = 4
    static let exhaleSeconds: TimeInterval = 6
    static let cycleSeconds: TimeInterval = inhaleSeconds + holdSeconds + exhaleSeconds

    /// `elapsed` is seconds since the breathing exercise itself started (i.e. since the
    /// session started, for Calm down — the whole session *is* the breathing exercise).
    static func state(atElapsed elapsed: TimeInterval) -> MindBreathingState {
        let clamped = max(0, elapsed)
        let completedBreaths = Int(clamped / cycleSeconds)
        let intoCycle = clamped - Double(completedBreaths) * cycleSeconds

        if intoCycle < inhaleSeconds {
            return MindBreathingState(
                phase: .inhale,
                secondsRemainingInPhase: Int(ceil(inhaleSeconds - intoCycle)),
                phaseProgress: intoCycle / inhaleSeconds,
                completedBreaths: completedBreaths
            )
        }
        if intoCycle < inhaleSeconds + holdSeconds {
            let intoPhase = intoCycle - inhaleSeconds
            return MindBreathingState(
                phase: .hold,
                secondsRemainingInPhase: Int(ceil(holdSeconds - intoPhase)),
                phaseProgress: intoPhase / holdSeconds,
                completedBreaths: completedBreaths
            )
        }
        let intoPhase = intoCycle - inhaleSeconds - holdSeconds
        return MindBreathingState(
            phase: .exhale,
            secondsRemainingInPhase: Int(ceil(exhaleSeconds - intoPhase)),
            phaseProgress: intoPhase / exhaleSeconds,
            completedBreaths: completedBreaths
        )
    }

    /// A strictly increasing integer identifying "which phase of which cycle" — e.g. cycle 0's
    /// inhale is 0, its hold is 1, its exhale is 2, cycle 1's inhale is 3, etc. Comparing this
    /// across two elapsed times reliably detects a phase boundary even when the phase *label*
    /// repeats every cycle (inhale → inhale).
    private static func phaseOrdinal(atElapsed elapsed: TimeInterval) -> Int {
        let clamped = max(0, elapsed)
        let cycle = Int(clamped / cycleSeconds)
        let intoCycle = clamped - Double(cycle) * cycleSeconds
        let withinCycle: Int
        if intoCycle < inhaleSeconds { withinCycle = 0 }
        else if intoCycle < inhaleSeconds + holdSeconds { withinCycle = 1 }
        else { withinCycle = 2 }
        return cycle * 3 + withinCycle
    }

    /// Whether a haptic ("zachte haptiek op elke fase-wissel") should fire between the two
    /// given elapsed times — i.e. at least one phase boundary falls inside `(previous, current]`.
    static func crossedPhaseBoundary(from previousElapsed: TimeInterval, to currentElapsed: TimeInterval) -> Bool {
        guard currentElapsed > previousElapsed else { return false }
        return phaseOrdinal(atElapsed: currentElapsed) != phaseOrdinal(atElapsed: previousElapsed)
    }
}
