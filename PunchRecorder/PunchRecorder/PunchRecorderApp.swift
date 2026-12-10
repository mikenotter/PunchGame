import SwiftUI
import UIKit

@main
struct PunchRecorderApp: App {
    @State private var receiver: WatchReceiver
    @State private var store: RecordingStore
    @State private var recorder: RecordingController

    init() {
        let receiver = WatchReceiver()
        let store = RecordingStore()
        _receiver = State(initialValue: receiver)
        _store = State(initialValue: store)
        _recorder = State(initialValue: RecordingController(store: store, receiver: receiver))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(receiver)
                .environment(store)
                .environment(recorder)
                // Keep the phone awake so it stays reachable while you record.
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }
}
