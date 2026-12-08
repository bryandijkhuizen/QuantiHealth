import CryptoKit
import Foundation

/// Local, per-account persistence for Training plans — same shape as DashboardCacheStore, but
/// a separate file/namespace since plans are never log data and must never be read or written
/// by any workout/Strava/Progressa sync path.
final class TrainingPlanStore {
    private let directory: URL
    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Quantivita", isDirectory: true)
        self.directory = directory
        self.fileManager = fileManager
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func load(accountId: String) -> TrainingPlanLibrary {
        guard let data = try? Data(contentsOf: fileURL(accountId: accountId)),
              let library = try? JSONDecoder().decode(TrainingPlanLibrary.self, from: data)
        else { return TrainingPlanLibrary() }
        return library
    }

    func save(accountId: String, library: TrainingPlanLibrary) {
        guard let data = try? JSONEncoder().encode(library) else { return }
        try? data.write(to: fileURL(accountId: accountId), options: [.atomic, .completeFileProtection])
    }

    func clear(accountId: String) {
        try? fileManager.removeItem(at: fileURL(accountId: accountId))
    }

    private func fileURL(accountId: String) -> URL {
        let digest = SHA256.hash(data: Data(accountId.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("training-plans-\(digest).json")
    }
}
