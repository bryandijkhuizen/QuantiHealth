import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Estimate.dc.html, schermen/21-About-estimates.png
public struct EstimateModel {
    /// Hoe zeker een waarde is; bepaalt de kleur van het woord rechts.
    public enum Trust: Sendable { case exact, close, estimate }
    public struct Row {
        public var name: String, word: String, trust: Trust
        /// `name` en `word` zijn Engelse sleutels.
        public init(_ name: String, _ word: String, _ trust: Trust) { self.name = name; self.word = word; self.trust = trust }
    }
    public var rows = [Row("Total time", "Measured", .exact), Row("Number of laps", "Counted", .exact),
                       Row("Average lap", "Close", .close), Row("One single lap", "Estimate", .estimate)]
    public init() {}

    public static let sample = EstimateModel()
}

public struct EstimateActions {
    public var back: () -> Void = {}
    public var done: () -> Void = {}
    public init() {}
}

public struct EstimateScreen: View {
    let m: EstimateModel, on: EstimateActions
    public init(_ model: EstimateModel, on: EstimateActions = EstimateActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            BackBar("Session", back: on.back)
        } content: {
            IntroB(title: L("Why an estimate?"),
                   text: L("Under a roof we can’t see exactly when you cross the lap line. We time you from corner to corner instead.")) {
                Icon("M12 7v5l3 2", size: 32, extra: [.circle(12, 12, r: 9, stroke: .current)])
            }
            VStack(alignment: .leading, spacing: 0) {
                CardTitle("What you can trust").padding(EdgeInsets(top: 12, leading: 0, bottom: 4, trailing: 0))
                ForEach(m.rows.indices, id: \.self) { i in
                    let r = m.rows[i]
                    HStack(spacing: 12) {
                        T(r.name).inter(16, 500).frame(maxWidth: .infinity, alignment: .leading)
                        T(r.word).sm(600).foregroundStyle(r.trust == .exact ? Tok.success : r.trust == .close ? Tok.ink : Tok.summit)
                    }
                    .row(minHeight: 56)
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 16).card()
            T("Records from an indoor rink keep this label. On an outdoor rink we use GPS and the lap line.").sm().mut().padding(.horizontal, 4)
        } footer: {
            BottomButtons { Button(action: on.done) { T("Got it") }.buttonStyle(.pri) }
        }
    }
}
