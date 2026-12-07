import WidgetKit
import SwiftUI

@main
struct KPAttendanceWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AttendanceHomeAndLockWidget()
        PunchLiveActivityWidget()
    }
}
