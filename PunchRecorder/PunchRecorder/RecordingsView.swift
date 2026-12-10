import SwiftUI
import UIKit

struct RecordingsView: View {
    @Environment(RecordingStore.self) private var store
    @State private var shareItem: ShareItem?
    @State private var exportError: String?
    @State private var confirmingDeleteAll = false

    var body: some View {
        List {
            if store.recordings.isEmpty {
                ContentUnavailableView("No Recordings", systemImage: "waveform",
                                       description: Text("Recorded windows appear here, grouped by label."))
            }
            ForEach(store.labels, id: \.self) { label in
                let items = store.recordings(for: label)
                Section("\(label) (\(items.count))") {
                    ForEach(items) { recording in
                        row(recording)
                            .swipeActions {
                                Button(role: .destructive) { store.delete(recording) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                ShareLink(item: recording.url)
                            }
                    }
                }
            }
        }
        .navigationTitle("Recordings")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Export All as ZIP", systemImage: "doc.zipper") { exportZip() }
                    Button("Share All CSV Files", systemImage: "square.and.arrow.up") {
                        shareItem = ShareItem(items: store.recordings.map(\.url))
                    }
                    Divider()
                    Button("Delete All", systemImage: "trash", role: .destructive) { confirmingDeleteAll = true }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(store.recordings.isEmpty)
            }
        }
        .refreshable { store.reload() }
        .onAppear { store.reload() }
        .sheet(item: $shareItem) { ActivityView(items: $0.items) }
        .confirmationDialog("Delete all recordings?", isPresented: $confirmingDeleteAll, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { store.deleteAll() }
        }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") {}
        } message: {
            Text(exportError ?? "")
        }
    }

    private func row(_ recording: RecordingStore.Recording) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(recording.name).font(.subheadline.monospaced()).lineLimit(1).truncationMode(.middle)
            Text("\(recording.date.formatted(date: .abbreviated, time: .standard)) · "
                 + ByteCountFormatter.string(fromByteCount: Int64(recording.bytes), countStyle: .file))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func exportZip() {
        do {
            shareItem = ShareItem(items: [try store.makeZipArchive()])
        } catch {
            exportError = error.localizedDescription
        }
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    let items: [URL]
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
