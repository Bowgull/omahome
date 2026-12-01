import AppIntents
import SwiftUI
import WidgetKit

// Control Center buttons (iOS 18, PLAN.md row 11), in the same extension as the lock card so no extra app slot:
// Talk opens OmaHome straight into talking; Reload WoW runs ReloadWowIntent without opening the app.
@available(iOS 18.0, *)
struct OmaTalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.bowgull.omahome.talk") {
            ControlWidgetButton(action: OpenTalkIntent()) {
                Label("Talk", systemImage: "mic.fill")
            }
        }
        .displayName("Talk")
        .description("Open OmaHome ready to talk into WoW chat.")
    }
}

@available(iOS 18.0, *)
struct OmaReloadControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.bowgull.omahome.reload") {
            ControlWidgetButton(action: ReloadWowIntent()) {
                Label("Reload WoW", systemImage: "arrow.clockwise")
            }
        }
        .displayName("Reload WoW")
        .description("Reload WoW's interface on Omashu.")
    }
}
