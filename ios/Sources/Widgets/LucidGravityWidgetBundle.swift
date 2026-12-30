import SwiftUI
import WidgetKit

@main
struct LucidGravityWidgetBundle: WidgetBundle {
    var body: some Widget {
        GravityHomeWidget()
        GravityLiveActivity()
        GravityLockControlWidget()
        GravityClimateControlWidget()
        GravityKeylessControlWidget()
        GravityFrunkControlWidget()
    }
}
