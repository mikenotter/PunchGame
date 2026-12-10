import CoreML
import Foundation
import Observation

/// One evaluated acceleration peak.
struct DetectionEvent: Identifiable {
    let id = UUID()
    let date: Date
    let peakG: Double
    /// Model output per class; empty if the peak was rejected before the model ran.
    let probabilities: [String: Double]
    /// Most likely class, if the model ran.
    let label: String?
    let confidence: Double
    let accepted: Bool
    /// Why the peak was rejected, if it was.
    let note: String?
}

/// Peak-triggered punch detection.
///
/// Mirrors how the training data was made (Tools/trim_punches.py): find an acceleration peak,
/// take `windowSize / 2` samples before it and the rest after it, and classify that one window
/// with fresh model state. A punch class above the confidence threshold is a detection.
@MainActor @Observable
final class PunchDetector {
    static let modelName = "PunchClassifier_v1"

    // MARK: Tunable
    /// Gravity-removed acceleration magnitude (g) a sample must reach to count as a peak.
    var peakThresholdG: Double = 3.0
    /// Minimum probability of the winning punch class to count as a detection.
    var confidenceThreshold: Double = 0.7
    /// After a peak is evaluated, ignore new peaks for this long (the arm coming back).
    let cooldownSeconds: Double = 0.3
    let sampleRate: Double = 100

    /// Only process the stream while the Detect tab is on screen.
    var isActive = false {
        didSet { if isActive != oldValue { resetStream() } }
    }

    // MARK: Output
    private(set) var lastDetection: DetectionEvent?
    private(set) var lastEvaluation: DetectionEvent?
    /// Recent evaluated peaks, newest first.
    private(set) var events: [DetectionEvent] = []
    private(set) var loadError: String?

    // MARK: Practice
    /// What the user says they're about to throw; nil = free mode (no tally).
    var expected: PunchType?
    /// expected punch → outcome label (detected class, or no_punch when rejected) → count.
    private(set) var tally: [PunchType: [String: Int]] = [:]

    // MARK: Model
    let classLabels: [String]
    let windowSize: Int
    @ObservationIgnored private let model: MLModel?
    @ObservationIgnored private let probabilityOutput: String
    /// (input name, column in MotionSample.floats)
    @ObservationIgnored private let featureColumns: [(name: String, column: Int)]
    @ObservationIgnored private let stateInputs: [(name: String, shape: [NSNumber])]

    // MARK: Stream state
    @ObservationIgnored private var buffer: [MotionSample] = []
    @ObservationIgnored private var bufferStart = 0       // stream index of buffer[0]
    @ObservationIgnored private var nextIndex = 0         // stream index of the next sample
    @ObservationIgnored private var pendingPeak: (index: Int, g: Double)?
    @ObservationIgnored private var cooldownUntil = 0     // stream index before which peaks are ignored

    private let receiver: WatchReceiver
    private let maxEvents = 25
    private let maxGapSeconds = 0.03
    private var prePeak: Int { windowSize / 2 }
    private var postPeak: Int { windowSize - prePeak }

    init(receiver: WatchReceiver) {
        self.receiver = receiver

        let csvColumns = MotionSample.csvHeader.split(separator: ",").dropFirst().map(String.init)
        var problem: String?
        var loaded: MLModel?
        if let url = Bundle.main.url(forResource: Self.modelName, withExtension: "mlmodelc") {
            do { loaded = try MLModel(contentsOf: url) } catch {
                problem = "Couldn't load \(Self.modelName): \(error.localizedDescription)"
            }
        } else {
            problem = "\(Self.modelName) isn't in the app bundle."
        }

        let description = loaded?.modelDescription
        let inputs = description?.inputDescriptionsByName ?? [:]
        featureColumns = csvColumns.enumerated()
            .filter { inputs[$0.element] != nil }
            .map { (name: $0.element, column: $0.offset) }
        stateInputs = inputs.values
            .filter { $0.name.lowercased().hasPrefix("state") }
            .compactMap { input in input.multiArrayConstraint.map { (name: input.name, shape: $0.shape) } }
        let unknown = Set(inputs.keys).subtracting(featureColumns.map(\.name)).subtracting(stateInputs.map(\.name))
        if loaded != nil && !unknown.isEmpty {
            problem = "Model needs inputs the app doesn't provide: \(unknown.sorted().joined(separator: ", "))"
        }

        windowSize = featureColumns.first
            .flatMap { inputs[$0.name]?.multiArrayConstraint?.shape.first?.intValue } ?? 30
        classLabels = (description?.classLabels ?? []).compactMap { $0 as? String }.sorted()
        probabilityOutput = description?.predictedProbabilitiesName ?? "labelProbability"
        model = problem == nil ? loaded : nil
        loadError = problem

        receiver.addSampleListener { [weak self] in self?.process($0) }
    }

    func resetTally() { tally = [:] }
    func clearLog() { events = []; lastDetection = nil; lastEvaluation = nil }

    // MARK: Stream processing

    private func resetStream() {
        buffer.removeAll(keepingCapacity: true)
        bufferStart = 0
        nextIndex = 0
        pendingPeak = nil
        cooldownUntil = 0
    }

    private func process(_ newSamples: [MotionSample]) {
        guard isActive, model != nil else { return }

        for sample in newSamples {
            let index = nextIndex
            nextIndex += 1
            buffer.append(sample)

            let g = Double((sample.accX * sample.accX + sample.accY * sample.accY + sample.accZ * sample.accZ).squareRoot())
            if index >= cooldownUntil, g >= peakThresholdG, g > (pendingPeak?.g ?? 0) {
                pendingPeak = (index, g)   // a bigger sample replaces the candidate and restarts the wait
            }
            // Evaluate once the samples after the peak have arrived.
            if let peak = pendingPeak, index >= peak.index + postPeak - 1 {
                pendingPeak = nil
                cooldownUntil = peak.index + Int(cooldownSeconds * sampleRate)
                evaluate(peakIndex: peak.index, peakG: peak.g)
            }
        }

        let keep = windowSize * 4
        if buffer.count > keep {
            let drop = buffer.count - keep
            buffer.removeFirst(drop)
            bufferStart += drop
        }
    }

    private func evaluate(peakIndex: Int, peakG: Double) {
        let start = peakIndex - prePeak - bufferStart
        guard start >= 0, start + windowSize <= buffer.count else {
            return log(rejected: "not enough data before the peak", peakG: peakG)
        }
        let window = Array(buffer[start ..< start + windowSize])
        let gap = zip(window, window.dropFirst()).map { $1.timestamp - $0.timestamp }.max() ?? 0
        guard gap <= maxGapSeconds else {
            return log(rejected: String(format: "gap of %.2f s (lost packets)", gap), peakG: peakG)
        }

        let probabilities: [String: Double]
        do {
            probabilities = try predict(window)
        } catch {
            return log(rejected: "model error: \(error.localizedDescription)", peakG: peakG)
        }
        guard let best = probabilities.max(by: { $0.value < $1.value }) else {
            return log(rejected: "model returned no probabilities", peakG: peakG)
        }

        let isPunch = best.key != PunchType.none.rawValue
        let accepted = isPunch && best.value >= confidenceThreshold
        let note: String? = accepted ? nil : (isPunch ? "below confidence threshold" : "classified as no punch")
        let event = DetectionEvent(date: Date(), peakG: peakG, probabilities: probabilities,
                                   label: best.key, confidence: best.value, accepted: accepted, note: note)
        lastEvaluation = event
        append(event)

        if accepted {
            lastDetection = event
            receiver.sendHaptic(LinkMessage.Haptic.detected)
        }
        if let expected {
            let outcome = accepted ? best.key : PunchType.none.rawValue
            tally[expected, default: [:]][outcome, default: 0] += 1
        }
    }

    private func log(rejected reason: String, peakG: Double) {
        append(DetectionEvent(date: Date(), peakG: peakG, probabilities: [:], label: nil,
                              confidence: 0, accepted: false, note: reason))
    }

    private func append(_ event: DetectionEvent) {
        events.insert(event, at: 0)
        if events.count > maxEvents { events.removeLast(events.count - maxEvents) }
    }

    /// Runs the model on one window with fresh (zeroed) state, as in training.
    private func predict(_ window: [MotionSample]) throws -> [String: Double] {
        guard let model else { throw CocoaError(.featureUnsupported) }
        let rows = window.map(\.floats)
        var features: [String: MLFeatureValue] = [:]

        for feature in featureColumns {
            let array = try MLMultiArray(shape: [NSNumber(value: windowSize)], dataType: .double)
            for (i, row) in rows.enumerated() {
                array[i] = NSNumber(value: Double(row[feature.column]))
            }
            features[feature.name] = MLFeatureValue(multiArray: array)
        }
        for state in stateInputs {
            let array = try MLMultiArray(shape: state.shape, dataType: .double)
            for i in 0..<array.count { array[i] = 0 }
            features[state.name] = MLFeatureValue(multiArray: array)
        }

        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: features))
        let raw = output.featureValue(for: probabilityOutput)?.dictionaryValue ?? [:]
        var result: [String: Double] = [:]
        for (key, value) in raw {
            if let label = key as? String { result[label] = value.doubleValue }
        }
        return result
    }
}
