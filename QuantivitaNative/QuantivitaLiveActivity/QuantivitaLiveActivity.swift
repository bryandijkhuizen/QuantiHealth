import SwiftUI
import WidgetKit

/// The Home and Lock Screen widgets. The target kept its name from when it also held the
/// workout Live Activity.
@main
struct QuantivitaLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        BodyBatteryHomeWidget()
        RecoveryWidget()
        StressWidget()
        TotalEnergyWidget()
        ActiveRestingEnergyWidget()
        VitalsOverviewWidget()
    }
}
