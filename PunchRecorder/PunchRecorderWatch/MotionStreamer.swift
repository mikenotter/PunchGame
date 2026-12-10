import Foundation
import HealthKit
import Observation
import WatchConnectivity
import WatchKit

/// Owns the streaming lifecycle on the watch: a workout session (keeps the app running
/// with the wrist down), the motion pipeline, and the WatchConnectivity session.
@MainActor @Observable
final class MotionStreamer: NSObject {
    private(set) var isStreaming = false
    private(set) var isPhoneReachable = false
    private(set) var stats = StreamStats()
    private(set) var workoutState = "Not started"
    private(set) var errorMessage: String?

    let sampleRate: Double = 100   // CMMotionManager max on watchOS
    let batchSize = 20             // 20 samples per packet → ~5 packets/s (up to 0.2 s added latency)

    @ObservationIgnored private let pipeline = MotionPipeline()
    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var workoutSession: HKWorkoutSession?

    override init() {
        super.init()
        pipeline.onStats = { [weak self] stats in
            Task { @MainActor in self?.stats = stats }
        }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func toggle() {
        if isStreaming { stop() } else { Task { await start() } }
    }

    func start() async {
        guard !isStreaming else { return }
        guard pipeline.isAvailable else {
            errorMessage = "Device motion is not available."
            return
        }
        errorMessage = nil
        isStreaming = true

        await startWorkout()
        guard isStreaming else { return }   // stopped while waiting for authorization

        pipeline.start(rateHz: sampleRate, batchSize: batchSize)
        send([LinkMessage.event: LinkMessage.streamStarted, LinkMessage.rate: sampleRate])
        WKInterfaceDevice.current().play(.start)
    }

    func stop() {
        guard isStreaming else { return }
        pipeline.stop()
        workoutSession?.end()
        workoutSession = nil
        isStreaming = false
        send([LinkMessage.event: LinkMessage.streamStopped])
        WKInterfaceDevice.current().play(.stop)
    }

    private func startWorkout() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            workoutState = "HealthKit unavailable"
            return
        }
        do {
            try await healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
            let config = HKWorkoutConfiguration()
            config.activityType = .boxing
            config.locationType = .indoor
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
            session.delegate = self
            session.startActivity(with: Date())
            workoutSession = session
        } catch {
            // Streaming still works without a workout, but stops when the screen turns off.
            workoutState = "No workout: \(error.localizedDescription)"
        }
    }

    private func send(_ message: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(message, replyHandler: nil, errorHandler: nil)
    }

    fileprivate func playHaptic(_ kind: String) {
        let type: WKHapticType
        switch kind {
        case LinkMessage.Haptic.tick: type = .click
        case LinkMessage.Haptic.start: type = .start
        default: type = .success
        }
        WKInterfaceDevice.current().play(type)
    }
}

extension MotionStreamer: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        Task { @MainActor in self.isPhoneReachable = reachable }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.isPhoneReachable = reachable }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard message[LinkMessage.event] as? String == LinkMessage.haptic,
              let kind = message[LinkMessage.kind] as? String else { return }
        Task { @MainActor in self.playHaptic(kind) }
    }
}

extension MotionStreamer: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState,
                                    date: Date) {
        let text: String
        switch toState {
        case .running: text = "Running"
        case .ended: text = "Ended"
        case .paused: text = "Paused"
        case .prepared: text = "Prepared"
        case .stopped: text = "Stopped"
        default: text = "Not started"
        }
        Task { @MainActor in self.workoutState = text }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.workoutState = "Failed: \(message)" }
    }
}
