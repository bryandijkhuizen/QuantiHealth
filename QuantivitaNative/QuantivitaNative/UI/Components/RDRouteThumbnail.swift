import MapKit
import SwiftUI

/// Small static map snapshot for an outdoor-activity log card (dec11 handoff part 4, point
/// 4: "kaart-thumbnail ... gecachet"). Renders once per workout id, then reuses the disk-
/// cached PNG on every later appearance — the route itself never changes once recorded, so
/// there's nothing to invalidate the cache for.
struct RDRouteThumbnail: View {
    @EnvironmentObject private var model: AppModel
    let workout: Workout

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                RDColor.separator
            }
        }
        .frame(height: 90)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if workout.stravaEnrichment?.computed?.isVirtual == true {
                Image(systemName: "bolt.horizontal.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(RDColor.ink)
                    .padding(6)
                    .background(.white, in: Circle())
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                    .padding(6)
            }
        }
        .task {
            if let cached = RouteThumbnailCache.shared.cachedImage(for: workout.id) {
                image = cached
                return
            }
            guard let coordinates = await model.outdoorRoute(for: workout), coordinates.count > 1 else { return }
            image = await RouteThumbnailCache.shared.render(coordinates: coordinates, workoutId: workout.id)
        }
    }
}

/// Disk-backed (Caches/, survives relaunch but not reinstalls, as appropriate for a
/// regenerable derived image) cache of rendered route thumbnails, keyed by workout id.
final class RouteThumbnailCache {
    static let shared = RouteThumbnailCache()
    private let directory: URL
    private var memoryCache: [String: UIImage] = [:]

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("route-thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func cachedImage(for workoutId: String) -> UIImage? {
        if let image = memoryCache[workoutId] { return image }
        guard let data = try? Data(contentsOf: fileURL(for: workoutId)), let image = UIImage(data: data) else { return nil }
        memoryCache[workoutId] = image
        return image
    }

    @MainActor
    func render(coordinates: [CLLocationCoordinate2D], workoutId: String, size: CGSize = CGSize(width: 240, height: 180)) async -> UIImage? {
        guard let region = RDOutdoorActivityDetailScreen.region(for: coordinates) else { return nil }
        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = size
        options.mapType = .mutedStandard
        options.showsBuildings = false

        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            snapshot.image.draw(at: .zero)
            guard let context = UIGraphicsGetCurrentContext() else { return }
            let path = UIBezierPath()
            for (index, coordinate) in coordinates.enumerated() {
                let point = snapshot.point(for: coordinate)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.setStrokeColor(UIColor(RDOutdoorActivityDetailScreen.routeColor).cgColor)
            context.setLineWidth(3)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            path.stroke()
        }
        memoryCache[workoutId] = image
        try? image.pngData()?.write(to: fileURL(for: workoutId))
        return image
    }

    private func fileURL(for workoutId: String) -> URL {
        directory.appendingPathComponent("\(workoutId).png")
    }
}
