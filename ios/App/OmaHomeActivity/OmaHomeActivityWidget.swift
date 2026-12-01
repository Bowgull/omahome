import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// OmaHome's lock-screen card (mockup 70, i-lock-real): a big gold Talk key and a small parchment Reload key, no text
// beyond "Talk". Talk opens omahome://talk (Apple only lets recording start with the app open); Reload runs
// ReloadWowIntent without opening the app.
private let gold = LinearGradient(colors: [Color(red: 1, green: 0.886, blue: 0.627), Color(red: 0.91, green: 0.663, blue: 0.235), Color(red: 0.659, green: 0.392, blue: 0.102)], startPoint: .top, endPoint: .bottom)
private let parch = Color(red: 0.906, green: 0.847, blue: 0.706)
private let ink = Color(red: 0.165, green: 0.078, blue: 0.02)
private let edge = Color(red: 0.227, green: 0.133, blue: 0.071)

struct OmaHomeActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OmaHomeAttributes.self) { _ in
            HStack(spacing: 10) {
                Link(destination: URL(string: "omahome://talk")!) {
                    HStack(spacing: 10) {
                        Image("mic").interpolation(.none).resizable().frame(width: 48, height: 46)
                        Text("Talk").font(.system(size: 19, weight: .heavy, design: .rounded)).foregroundStyle(ink)
                    }
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .background(gold, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(edge, lineWidth: 2))
                }
                .layoutPriority(2)
                Button(intent: ReloadWowIntent()) {
                    Image("reload").interpolation(.none).resizable().frame(width: 36, height: 36)
                        .frame(width: 92, height: 62)
                        .background(parch, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(edge, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .activityBackgroundTint(Color.black.opacity(0.45))
        } dynamicIsland: { _ in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        Link(destination: URL(string: "omahome://talk")!) {
                            Text("Talk").font(.system(size: 17, weight: .heavy, design: .rounded)).foregroundStyle(ink)
                                .frame(maxWidth: .infinity, minHeight: 48).background(gold, in: RoundedRectangle(cornerRadius: 14))
                        }
                        Button(intent: ReloadWowIntent()) {
                            Image("reload").interpolation(.none).resizable().frame(width: 28, height: 28)
                                .frame(width: 72, height: 48).background(parch, in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain)
                    }
                }
            } compactLeading: {
                Image("mic").interpolation(.none).resizable().frame(width: 20, height: 19)
            } compactTrailing: {
                Image("reload").interpolation(.none).resizable().frame(width: 16, height: 16)
            } minimal: {
                Image("mic").interpolation(.none).resizable().frame(width: 18, height: 17)
            }
            .widgetURL(URL(string: "omahome://talk"))
        }
    }
}
