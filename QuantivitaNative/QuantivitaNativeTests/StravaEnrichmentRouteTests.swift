import CoreLocation
import XCTest
@testable import QuantivitaNative

/// Covers the virtual-activity map fallback: StravaEnrichment.Detail.mapPolyline (decoded
/// server-side from Strava's polyline, see strava-enrichment.js decodePolyline) turned into
/// map-ready coordinates, and AppModel.outdoorRoute falling back to it when HealthKit has none.
final class StravaEnrichmentRouteTests: XCTestCase {
    func testRouteCoordinatesConvertsLatLonPairs() {
        let detail = StravaEnrichment.Detail(mapPolyline: [[38.5, -120.2], [40.7, -120.95]])
        let coordinates = detail.routeCoordinates
        XCTAssertEqual(coordinates?.count, 2)
        XCTAssertEqual(coordinates?[0].latitude, 38.5)
        XCTAssertEqual(coordinates?[0].longitude, -120.2)
        XCTAssertEqual(coordinates?[1].latitude, 40.7)
    }

    func testRouteCoordinatesIsNilWithoutEnoughPoints() {
        XCTAssertNil(StravaEnrichment.Detail(mapPolyline: nil).routeCoordinates)
        XCTAssertNil(StravaEnrichment.Detail(mapPolyline: []).routeCoordinates)
        XCTAssertNil(StravaEnrichment.Detail(mapPolyline: [[38.5, -120.2]]).routeCoordinates)
    }

    func testDetailDecodesMapPolylineFromServerJSON() throws {
        let json = """
        { "sportType": "VirtualRide", "trainer": true, "deviceWatts": false, "mapPolyline": [[38.5, -120.2], [40.7, -120.95]] }
        """.data(using: .utf8)!
        let detail = try JSONDecoder().decode(StravaEnrichment.Detail.self, from: json)
        XCTAssertEqual(detail.routeCoordinates?.count, 2)
    }

    func testComputedIsVirtualDecodesFromServerJSON() throws {
        let json = """
        { "isVirtual": true, "hasPowerMeter": false }
        """.data(using: .utf8)!
        let computed = try JSONDecoder().decode(StravaEnrichment.Computed.self, from: json)
        XCTAssertTrue(computed.isVirtual)
    }
}
