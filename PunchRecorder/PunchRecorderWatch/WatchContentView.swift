import SwiftUI

struct WatchContentView: View {
    @Environment(MotionStreamer.self) private var streamer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    streamer.toggle()
                } label: {
                    Label(streamer.isStreaming ? "Stop" : "Stream",
                          systemImage: streamer.isStreaming ? "stop.fill" : "dot.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .tint(streamer.isStreaming ? .red : .green)

                statusRow("iPhone", streamer.isPhoneReachable ? "Connected" : "Not reachable",
                          ok: streamer.isPhoneReachable)
                statusRow("Workout", streamer.workoutState, ok: streamer.workoutState == "Running")
                statusRow("Samples", "\(streamer.stats.samples)", ok: true)
                statusRow("Packets",
                          "\(streamer.stats.packetsSent) sent · \(streamer.stats.packetsFailed) failed · "
                          + "\(streamer.stats.packetsSkipped) skipped",
                          ok: streamer.stats.packetsLost == 0)

                if let lastError = streamer.stats.lastError {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Last error").font(.caption2).foregroundStyle(.secondary)
                        Text(lastError).font(.caption2).foregroundStyle(.orange)
                    }
                }

                if let error = streamer.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Punch")
    }

    private func statusRow(_ title: String, _ value: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.footnote).foregroundStyle(ok ? Color.primary : Color.orange)
        }
    }
}
