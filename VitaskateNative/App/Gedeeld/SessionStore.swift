import Foundation
import VitaskateKit

/// Bestanden op het toestel, en per sessie de stand van Apple Gezondheid.
enum SessionStore {
    static let folder = URL.documentsDirectory
    private static let defaults = UserDefaults.standard

    static func newURL(for h: RecordingHeader) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmm"
        let name = "\(f.string(from: h.start))_\(h.source.rawValue)_\(h.id.uuidString.prefix(4))"
        return folder.appending(path: name).appendingPathExtension(RecordingFile.fileExtension)
    }

    static func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == RecordingFile.fileExtension }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func delete(_ url: URL) throws { try FileManager.default.removeItem(at: url) }

    /// De sessie die nu loopt. Staat hier bij het openen nog iets, dan stopte de app (FO-10).
    static var active: URL? {
        get { defaults.string(forKey: "active").map { folder.appending(path: $0) } }
        set { defaults.set(newValue?.lastPathComponent, forKey: "active") }
    }

    static func health(_ id: UUID) -> HealthState? {
        defaults.string(forKey: "health." + id.uuidString).flatMap(HealthState.init)
    }
    static func setHealth(_ s: HealthState, for id: UUID) {
        defaults.set(s.rawValue, forKey: "health." + id.uuidString)
    }
}
