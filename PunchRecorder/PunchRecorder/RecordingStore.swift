import Foundation
import Observation

/// Makes a label safe for use as a folder / file name (and as a comma-separated list entry).
func sanitizedLabel(_ raw: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "_")
    return String(trimmed.unicodeScalars.filter { allowed.contains($0) }.map(Character.init))
}

/// Saves recordings as CSV files in Documents/Recordings/<label>/<label>_<timestamp>.csv.
/// That folder-per-label layout is what Create ML's Activity Classifier expects.
@MainActor @Observable
final class RecordingStore {
    struct Recording: Identifiable, Hashable {
        let url: URL
        let label: String
        let date: Date
        let bytes: Int
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    private(set) var recordings: [Recording] = []
    let root: URL

    private static let fileDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f
    }()

    init() {
        root = URL.documentsDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    var labels: [String] {
        Array(Set(recordings.map(\.label))).sorted()
    }

    func recordings(for label: String) -> [Recording] {
        recordings.filter { $0.label == label }
    }

    @discardableResult
    func save(_ samples: [MotionSample], label: String) throws -> URL {
        let folder = sanitizedLabel(label).isEmpty ? "unlabeled" : sanitizedLabel(label)
        let dir = root.appending(path: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = nextNumberedURL(in: dir, label: folder)

        let t0 = samples.first?.timestamp ?? 0
        var csv = MotionSample.csvHeader + "\n"
        csv.reserveCapacity(samples.count * 120)
        for sample in samples {
            csv += sample.csvRow(relativeTo: t0)
            csv += "\n"
        }
        try csv.write(to: url, atomically: true, encoding: .utf8)
        reload()
        return url
    }

    /// Returns `<label>_NNN.csv`, one higher than the highest number already in the folder.
    /// Using the highest number (not the file count) means deleting a recording never causes
    /// a later one to reuse — and overwrite — an existing name.
    private func nextNumberedURL(in dir: URL, label: String) -> URL {
        let prefix = "\(label)_"
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? []
        let highest = existing.compactMap { name -> Int? in
            guard name.hasPrefix(prefix), name.lowercased().hasSuffix(".csv") else { return nil }
            return Int(name.dropFirst(prefix.count).dropLast(4))
        }.max() ?? 0

        var number = highest + 1
        var url: URL
        repeat {
            url = dir.appending(path: prefix + String(format: "%03d", number) + ".csv")
            number += 1
        } while FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        return url
    }

    func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .isDirectoryKey]
        var found: [Recording] = []
        let labelDirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys)) ?? []
        for dir in labelDirs where (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
            for file in files where file.pathExtension.lowercased() == "csv" {
                let values = try? file.resourceValues(forKeys: Set(keys))
                found.append(Recording(url: file,
                                       label: dir.lastPathComponent,
                                       date: values?.creationDate ?? .distantPast,
                                       bytes: values?.fileSize ?? 0))
            }
        }
        recordings = found.sorted { $0.date > $1.date }
    }

    func delete(_ recording: Recording) {
        try? FileManager.default.removeItem(at: recording.url)
        reload()
    }

    func deleteAll() {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    /// Zips the whole Recordings folder (keeping the label subfolders) into a temporary file.
    func makeZipArchive() throws -> URL {
        var coordinatorError: NSError?
        var result: Result<URL, Error> = .failure(CocoaError(.fileReadUnknown))
        let stamp = Self.fileDateFormatter.string(from: Date())

        NSFileCoordinator().coordinate(readingItemAt: root, options: .forUploading, error: &coordinatorError) { zipURL in
            let destination = FileManager.default.temporaryDirectory.appending(path: "PunchRecordings_\(stamp).zip")
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: zipURL, to: destination)
                result = .success(destination)
            } catch {
                result = .failure(error)
            }
        }
        if let coordinatorError { throw coordinatorError }
        return try result.get()
    }
}
