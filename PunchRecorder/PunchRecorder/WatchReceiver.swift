import Foundation
import Observation
import WatchConnectivity

/// Receives the live motion stream from the watch.
@MainActor @Observable
final class WatchReceiver: NSObject {
    private(set) var isPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var isReachable = false
    private(set) var isWatchStreaming = false
    private(set) var measuredRate: Double = 0
    private(set) var packetsReceived = 0
    /// Packets that arrived but couldn't be decoded (usually a watch/phone build mismatch).
    private(set) var packetsUnreadable = 0
    /// Format version byte of the last unreadable packet, if any.
    private(set) var lastUnreadableVersion: UInt8?
    /// Rolling window of the most recent samples, for the live charts.
    private(set) var liveSamples: [MotionSample] = []

    let liveWindowSeconds: Double = 3

    /// Called on the main actor for every received batch (recorder, detector, …).
    @ObservationIgnored private var sampleListeners: [([MotionSample]) -> Void] = []

    func addSampleListener(_ listener: @escaping ([MotionSample]) -> Void) {
        sampleListeners.append(listener)
    }

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func sendHaptic(_ kind: String) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([LinkMessage.event: LinkMessage.haptic, LinkMessage.kind: kind],
                            replyHandler: nil, errorHandler: nil)
    }

    fileprivate func recordUnreadable(version: UInt8?) {
        packetsUnreadable += 1
        lastUnreadableVersion = version
    }

    fileprivate func ingest(_ samples: [MotionSample]) {
        packetsReceived += 1
        guard !samples.isEmpty else { return }
        isWatchStreaming = true

        liveSamples.append(contentsOf: samples)
        if let last = liveSamples.last?.timestamp,
           let firstKept = liveSamples.firstIndex(where: { $0.timestamp >= last - liveWindowSeconds }),
           firstKept > 0 {
            liveSamples.removeFirst(firstKept)
        }
        if let first = liveSamples.first, let last = liveSamples.last, last.timestamp > first.timestamp {
            measuredRate = Double(liveSamples.count - 1) / (last.timestamp - first.timestamp)
        }

        for listener in sampleListeners { listener(samples) }
    }

    fileprivate struct SessionState: Sendable {
        let isPaired: Bool
        let isWatchAppInstalled: Bool
        let isReachable: Bool

        init(_ session: WCSession) {
            isPaired = session.isPaired
            isWatchAppInstalled = session.isWatchAppInstalled
            isReachable = session.isReachable
        }
    }

    fileprivate func update(_ state: SessionState) {
        isPaired = state.isPaired
        isWatchAppInstalled = state.isWatchAppInstalled
        isReachable = state.isReachable
        if !isReachable { isWatchStreaming = false }
    }

    nonisolated fileprivate func publish(_ session: WCSession) {
        let state = SessionState(session)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.update(state) }
        }
    }

    fileprivate func handleEvent(_ event: String) {
        switch event {
        case LinkMessage.streamStarted:
            isWatchStreaming = true
        case LinkMessage.streamStopped:
            isWatchStreaming = false
            measuredRate = 0
        default:
            break
        }
    }
}

extension WatchReceiver: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let samples = MotionPacket.decode(messageData) else {
            let version = messageData.first
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.recordUnreadable(version: version) }
            }
            return
        }
        // DispatchQueue.main preserves FIFO order of packets.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.ingest(samples) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let event = message[LinkMessage.event] as? String else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handleEvent(event) }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        publish(session)
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        publish(session)
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        publish(session)
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
