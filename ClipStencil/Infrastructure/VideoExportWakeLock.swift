import UIKit

@MainActor
enum VideoExportWakeLock {
    private static var activeExports = 0
    private static var previousIdleTimerDisabled = false

    static func begin() {
        let application = UIApplication.shared
        if activeExports == 0 {
            previousIdleTimerDisabled = application.isIdleTimerDisabled
            application.isIdleTimerDisabled = true
        }
        activeExports += 1
    }

    static func end() {
        activeExports -= 1
        if activeExports == 0 {
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        }
    }
}
