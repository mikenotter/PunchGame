import SwiftUI

struct ContentView: View {
    @Environment(WatchReceiver.self) private var receiver
    @Environment(RecordingController.self) private var recorder
    @Environment(RecordingStore.self) private var store

    @AppStorage("selectedPunch") private var selectedPunch: PunchType = .center
    @AppStorage("countdown") private var countdownEnabled = true
    @AppStorage("autoStop") private var autoStopSeconds = 0.0

    var body: some View {
        NavigationStack {
            List {
                watchSection
                liveSection
                recordSection
                Section {
                    NavigationLink {
                        RecordingsView()
                    } label: {
                        LabeledContent("Recordings", value: "\(store.recordings.count)")
                    }
                }
            }
            .navigationTitle("Punch Recorder")
        }
    }

    // MARK: Sections

    private var watchSection: some View {
        Section("Watch") {
            statusRow("Paired", receiver.isPaired)
            statusRow("App installed", receiver.isWatchAppInstalled)
            statusRow("Reachable", receiver.isReachable)
            LabeledContent("Stream") {
                Text(receiver.isWatchStreaming
                     ? String(format: "%.0f Hz", receiver.measuredRate)
                     : "Not streaming — tap Stream on the watch")
                    .foregroundStyle(receiver.isWatchStreaming ? .green : .secondary)
            }
            LabeledContent("Packets", value: "\(receiver.packetsReceived) received")
            if receiver.packetsUnreadable > 0 {
                Text("\(receiver.packetsUnreadable) unreadable packets: watch sent format "
                     + "v\(receiver.lastUnreadableVersion.map(String.init) ?? "?"), phone expects "
                     + "v\(MotionPacket.version). Reinstall both apps from the same build.")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private var liveSection: some View {
        Section("Live") {
            LiveChartView(title: "Acceleration", unit: "g", samples: receiver.liveSamples,
                          window: receiver.liveWindowSeconds) { ($0.accX, $0.accY, $0.accZ) }
            LiveChartView(title: "Rotation rate", unit: "rad/s", samples: receiver.liveSamples,
                          window: receiver.liveWindowSeconds) { ($0.gyroX, $0.gyroY, $0.gyroZ) }
        }
    }

    private var recordSection: some View {
        Section("Record") {
            Picker("Punch", selection: $selectedPunch) {
                ForEach(PunchType.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(recorder.phase != .idle)

            Toggle("3-second countdown", isOn: $countdownEnabled)
            Picker("Duration", selection: $autoStopSeconds) {
                Text("Manual stop").tag(0.0)
                ForEach([1.0, 2.0, 3.0, 5.0, 10.0], id: \.self) { Text("\(Int($0)) s").tag($0) }
            }

            recordButton
                .disabled(recorder.phase == .idle && !receiver.isWatchStreaming)

            if let error = recorder.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            } else if let saved = recorder.lastSaved {
                Text("Saved \(saved.lastPathComponent)").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var recordButton: some View {
        Button {
            if recorder.phase == .idle {
                recorder.start(label: selectedPunch.rawValue, countdown: countdownEnabled, autoStopSeconds: autoStopSeconds)
            } else {
                recorder.stop()
            }
        } label: {
            Group {
                switch recorder.phase {
                case .idle:
                    Label("Record \(selectedPunch.rawValue)", systemImage: "record.circle")
                case .countdown(let n):
                    Text("\(n)…  (tap to cancel)")
                case .recording:
                    Label(String(format: "Stop  ·  %.1f s  ·  %d samples", recorder.elapsed, recorder.sampleCount),
                          systemImage: "stop.circle.fill")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(recorder.phase == .idle ? .accentColor : .red)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private func statusRow(_ title: String, _ ok: Bool) -> some View {
        LabeledContent(title) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(ok ? .green : .secondary)
        }
    }
}
