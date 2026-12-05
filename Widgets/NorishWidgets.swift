import SwiftUI
import WidgetKit

@main
struct NorishWidgets: WidgetBundle {
    var body: some Widget {
        PlanWidget()
        GroceriesWidget()
        CookTimerLiveActivity()
    }
}
