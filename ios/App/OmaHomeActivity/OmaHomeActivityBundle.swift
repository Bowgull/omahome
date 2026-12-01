import SwiftUI
import WidgetKit

// One extension: the lock-screen card and, on iOS 18, the two Control Center buttons.
@main
struct OmaHomeActivityBundle: WidgetBundle {
    var body: some Widget {
        OmaHomeActivityWidget()
        if #available(iOS 18.0, *) {
            OmaTalkControl()
            OmaReloadControl()
        }
    }
}
