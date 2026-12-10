import SwiftUI

@main
struct PunchRecorderWatchApp: App {
    @State private var streamer = MotionStreamer()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                WatchContentView()
            }
            .environment(streamer)
        }
    }
}
