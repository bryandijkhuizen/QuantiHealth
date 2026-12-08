import SwiftUI

struct RDStatTile: View {
    let value: String
    let label: String
    var valueSuffix: String? = nil
    var valueSize: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: valueSize, weight: .bold)).foregroundStyle(RDColor.ink)
                if let valueSuffix {
                    Text(valueSuffix).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                }
            }
            Text(label).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }
}

/// Horizontal run of stat tiles with the mockups' consistent 24pt gap (workout-card stats row).
struct RDStatRow: View {
    let tiles: [RDStatTile]
    var body: some View {
        HStack(spacing: RDSpacing.xl + 4) { ForEach(tiles.indices, id: \.self) { tiles[$0] } }
    }
}

/// Grid of stat tiles with the mockups' 16pt gap (Detail's duration/energy/heart-rate grid).
struct RDStatGrid: View {
    let tiles: [RDStatTile]
    var columns: Int = 2
    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.lg), count: columns),
            alignment: .leading, spacing: RDSpacing.lg
        ) {
            ForEach(tiles.indices, id: \.self) { tiles[$0] }
        }
    }
}
