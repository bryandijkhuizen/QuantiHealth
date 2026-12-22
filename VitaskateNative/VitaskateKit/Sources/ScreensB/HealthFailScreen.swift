import SwiftUI
import VitaskateUI

// Ontwerp: prototype/HealthFail.dc.html, schermen/30-Not-in-Apple-Health.png
public struct HealthFailModel {
    /// Waar zodra het opslaan in Apple Gezondheid alsnog gelukt is.
    public var saved = false
    public init() {}

    public static let sample = HealthFailModel()
    public static let sampleSaved: HealthFailModel = { var m = HealthFailModel(); m.saved = true; return m }()
}

public struct HealthFailActions {
    public var back: () -> Void = {}
    public var retry: () -> Void = {}
    public var checkPermission: () -> Void = {}
    public var done: () -> Void = {}
    public init() {}
}

public struct HealthFailScreen: View {
    let m: HealthFailModel, on: HealthFailActions
    public init(_ model: HealthFailModel, on: HealthFailActions = HealthFailActions()) { m = model; self.on = on }

    public var body: some View {
        let tone = m.saved ? Tok.success : Tok.summit
        Screen {
            BackBar("Session", back: on.back)
        } content: {
            IntroB(title: m.saved ? L("All saved") : L("Not in Apple Health yet"),
                   text: m.saved ? L("Your session is in Apple Health. Quantivita can read it now.")
                       : L("Apple Health didn’t respond. Your session is safe in this app.")) {
                Icon(PathB.heart, size: 32)
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    T("Saved in Vitaskate").inter(16, 600).frame(maxWidth: .infinity, alignment: .leading)
                    RowCheck()
                }
                .row(border: false)
                HStack(spacing: 12) {
                    T("Apple Health").inter(16, 600).frame(maxWidth: .infinity, alignment: .leading)
                    T(m.saved ? "Saved" : "Waiting").sm(600).foregroundStyle(tone)
                }
                .row()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        T("Quantivita").inter(16, 600)
                        T("Reads from Apple Health").sm().mut()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    T(m.saved ? "Available" : "Waiting").sm(600).foregroundStyle(tone)
                }
                .row()
            }
            .padding(.vertical, 4).padding(.horizontal, 16).card()
        } footer: {
            BottomButtons {
                if m.saved {
                    Button(action: on.done) { T("Done") }.buttonStyle(.pri)
                } else {
                    Button(action: on.retry) { T("Try again") }.buttonStyle(.pri)
                    Button(action: on.checkPermission) { T("Check permission") }.buttonStyle(.secBig)
                }
            }
        }
    }
}
