import ActivityKit
import SwiftUI
import WidgetKit

// The quiet lock-screen card (sheet 132): the fire, his level and place. No buttons; a tap opens the app on its last page.
struct OmaHomeActivityWidget: Widget {
    private func fire(_ size: CGFloat) -> some View {
        Image("fire").resizable().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size / 4))
    }
    private func words(_ c: ActivityViewContext<OmaHomeAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(c.state.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            // no word from the laptop for a while: don't claim he is still there
            Text(c.isStale ? "Tap to open" : c.state.body).font(.system(size: 16)).lineLimit(1)
        }
        .foregroundStyle(.white)
    }
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OmaHomeAttributes.self) { c in
            HStack(spacing: 12) { fire(40); words(c); Spacer(minLength: 0) }
                .padding(13)
                .activityBackgroundTint(Color(red: 0.17, green: 0.125, blue: 0.137).opacity(0.6))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "omahome://open"))
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { fire(40) }
                DynamicIslandExpandedRegion(.center) { words(c) }
            } compactLeading: { fire(22) } compactTrailing: { EmptyView() } minimal: { fire(22) }
            .widgetURL(URL(string: "omahome://open"))
        }
    }
}
