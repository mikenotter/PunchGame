import SwiftUI

struct DetectView: View {
    @Environment(PunchDetector.self) private var detector
    @Environment(WatchReceiver.self) private var receiver

    var body: some View {
        @Bindable var detector = detector

        NavigationStack {
            List {
                if let error = detector.loadError {
                    Section { Text(error).foregroundStyle(.red) }
                }

                Section {
                    LabeledContent("Stream") {
                        Text(receiver.isWatchStreaming
                             ? String(format: "%.0f Hz", receiver.measuredRate)
                             : "Not streaming — tap Stream on the watch")
                            .foregroundStyle(receiver.isWatchStreaming ? .green : .secondary)
                    }
                    lastDetectionView
                }

                Section("Last evaluated peak") {
                    ForEach(detector.classLabels, id: \.self) { label in
                        probabilityRow(label, detector.lastEvaluation?.probabilities[label] ?? 0)
                    }
                }

                Section {
                    Picker("Throwing", selection: $detector.expected) {
                        Text("Free").tag(nil as PunchType?)
                        ForEach(PunchType.allCases) { Text($0.displayName).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented)
                    tallyRows
                    Button("Reset tally", role: .destructive) { detector.resetTally() }
                        .disabled(detector.tally.isEmpty)
                } header: {
                    Text("Practice")
                } footer: {
                    Text("Pick what you're about to throw. Every evaluated peak is counted; a rejected peak counts as None.")
                }

                Section("Thresholds") {
                    sliderRow("Peak", String(format: "%.1f g", detector.peakThresholdG)) {
                        Slider(value: $detector.peakThresholdG, in: 1...10, step: 0.5)
                    }
                    sliderRow("Confidence", "\(Int((detector.confidenceThreshold * 100).rounded()))%") {
                        Slider(value: $detector.confidenceThreshold, in: 0.4...0.99, step: 0.05)
                    }
                }

                Section {
                    if detector.events.isEmpty {
                        Text("No peaks yet").foregroundStyle(.secondary)
                    }
                    ForEach(detector.events) { eventRow($0) }
                } header: {
                    HStack {
                        Text("Log")
                        Spacer()
                        Button("Clear") { detector.clearLog() }
                            .font(.caption)
                            .disabled(detector.events.isEmpty)
                    }
                }
            }
            .navigationTitle("Detect")
        }
        .onAppear { detector.isActive = true }
        .onDisappear { detector.isActive = false }
    }

    // MARK: Pieces

    private var lastDetectionView: some View {
        VStack(spacing: 4) {
            if let event = detector.lastDetection, let label = event.label {
                Text(displayName(label))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(color(for: label))
                Text("\(percent(event.confidence)) · peak \(String(format: "%.1f", event.peakG)) g · "
                     + event.date.formatted(date: .omitted, time: .standard))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Throw a punch")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .id(detector.lastDetection?.id)
        .transition(.scale.combined(with: .opacity))
        .animation(.spring(duration: 0.25), value: detector.lastDetection?.id)
    }

    @ViewBuilder private var tallyRows: some View {
        ForEach(PunchType.allCases) { type in
            if let outcomes = detector.tally[type], !outcomes.isEmpty {
                let total = outcomes.values.reduce(0, +)
                let correct = outcomes[type.rawValue] ?? 0
                let wrong = outcomes.filter { $0.key != type.rawValue }.sorted { $0.value > $1.value }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(type.displayName).bold()
                        Spacer()
                        Text("\(correct)/\(total) correct").monospacedDigit()
                    }
                    if !wrong.isEmpty {
                        Text(wrong.map { "\(displayName($0.key)) ×\($0.value)" }.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func probabilityRow(_ label: String, _ p: Double) -> some View {
        HStack {
            Text(displayName(label)).frame(width: 90, alignment: .leading)
            ProgressView(value: p).tint(color(for: label))
            Text(percent(p)).monospacedDigit().frame(width: 48, alignment: .trailing)
        }
    }

    private func sliderRow<S: View>(_ title: String, _ value: String, @ViewBuilder slider: () -> S) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: value)
            slider()
        }
    }

    private func eventRow(_ event: DetectionEvent) -> some View {
        HStack {
            Image(systemName: event.accepted ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(event.accepted ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.label.map { "\(displayName($0)) \(percent(event.confidence))" } ?? "Not evaluated")
                    .font(.subheadline)
                Text(([String(format: "peak %.1f g", event.peakG)] + [event.note].compactMap { $0 })
                        .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(event.date.formatted(date: .omitted, time: .standard))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Helpers

    private func displayName(_ label: String) -> String {
        PunchType(rawValue: label)?.displayName ?? label
    }

    private func color(for label: String) -> Color {
        switch PunchType(rawValue: label) {
        case .upward: .orange
        case .center: .blue
        case .downward: .purple
        default: .gray
        }
    }

    private func percent(_ p: Double) -> String {
        "\(Int((p * 100).rounded()))%"
    }
}
