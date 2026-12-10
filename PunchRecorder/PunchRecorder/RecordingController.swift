import Foundation
import Observation

/// Captures windows of the live stream and hands them to the store.
@MainActor @Observable
final class RecordingController {
    enum Phase: Equatable {
        case idle
        case countdown(Int)
        case recording
    }

    private(set) var phase: Phase = .idle
    private(set) var sampleCount = 0
    private(set) var elapsed: Double = 0
    private(set) var lastSaved: URL?
    private(set) var lastError: String?

    @ObservationIgnored private var samples: [MotionSample] = []
    @ObservationIgnored private var label = ""
    @ObservationIgnored private var autoStopSeconds: Double = 0
    @ObservationIgnored private var countdownTask: Task<Void, Never>?

    private let store: RecordingStore
    private let receiver: WatchReceiver

    init(store: RecordingStore, receiver: WatchReceiver) {
        self.store = store
        self.receiver = receiver
        receiver.addSampleListener { [weak self] in self?.append($0) }
    }

    /// - Parameters:
    ///   - countdown: play a 3-2-1 countdown (with watch haptics) before recording.
    ///   - autoStopSeconds: 0 = record until `stop()`; otherwise stop after this much data.
    func start(label: String, countdown: Bool, autoStopSeconds: Double) {
        guard phase == .idle else { return }
        self.label = label
        self.autoStopSeconds = autoStopSeconds
        lastError = nil

        guard countdown else { return beginRecording() }
        countdownTask = Task {
            for n in stride(from: 3, through: 1, by: -1) {
                phase = .countdown(n)
                receiver.sendHaptic(LinkMessage.Haptic.tick)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            beginRecording()
        }
    }

    func stop() {
        switch phase {
        case .countdown:
            countdownTask?.cancel()
            phase = .idle
        case .recording:
            finish()
        case .idle:
            break
        }
    }

    private func beginRecording() {
        samples = []
        sampleCount = 0
        elapsed = 0
        phase = .recording
        receiver.sendHaptic(LinkMessage.Haptic.start)
    }

    private func append(_ newSamples: [MotionSample]) {
        guard phase == .recording else { return }
        samples.append(contentsOf: newSamples)

        guard let first = samples.first, let last = samples.last else { return }
        elapsed = last.timestamp - first.timestamp
        sampleCount = samples.count

        if autoStopSeconds > 0 && elapsed >= autoStopSeconds {
            samples.removeAll { $0.timestamp - first.timestamp >= autoStopSeconds }
            finish()
        }
    }

    private func finish() {
        phase = .idle
        receiver.sendHaptic(LinkMessage.Haptic.stop)
        defer { samples = [] }

        guard !samples.isEmpty else {
            lastError = "No samples received — is the watch streaming?"
            return
        }
        do {
            lastSaved = try store.save(samples, label: label)
        } catch {
            lastError = error.localizedDescription
        }
    }
}
