import SwiftUI
import UIKit

@main
struct PunchRecorderApp: App {
    @State private var receiver: WatchReceiver
    @State private var store: RecordingStore
    @State private var recorder: RecordingController
    @State private var detector: PunchDetector

    init() {
        let receiver = WatchReceiver()
        let store = RecordingStore()
        _receiver = State(initialValue: receiver)
        _store = State(initialValue: store)
        _recorder = State(initialValue: RecordingController(store: store, receiver: receiver))
        _detector = State(initialValue: PunchDetector(receiver: receiver))
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                ContentView()
                    .tabItem { Label("Record", systemImage: "record.circle") }
                DetectView()
                    .tabItem { Label("Detect", systemImage: "figure.boxing") }
            }
            .environment(receiver)
            .environment(store)
            .environment(recorder)
            .environment(detector)
            // Keep the phone awake so it stays reachable while you record.
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }
}
