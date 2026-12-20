import XCTest
@testable import QuantivitaNative

final class SharedAccountTests: XCTestCase {
    func testConfigIsOnlyUsableWhenServerEnablesIt() throws {
        let decode = { (json: String) in try JSONDecoder().decode(SharedSignInConfig.self, from: Data(json.utf8)) }
        XCTAssertNil(try decode(#"{"enabled":false}"#).endpoint)
        XCTAssertNil(try decode(#"{"enabled":true,"supabaseUrl":"https://db.example.com","supabaseAnonKey":""}"#).endpoint)
        let endpoint = try XCTUnwrap(try decode(#"{"enabled":true,"supabaseUrl":"https://db.example.com","supabaseAnonKey":"anon"}"#).endpoint)
        XCTAssertEqual(endpoint.url.absoluteString, "https://db.example.com")
        XCTAssertEqual(endpoint.anonKey, "anon")
    }

    func testSessionDecodesSupabaseTokenResponse() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let json = #"{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"u-1"}}"#
        let session = try SharedSession.decode(Data(json.utf8), now: now)
        XCTAssertEqual(session, SharedSession(accessToken: "a", refreshToken: "r", userId: "u-1",
                                              expiresAt: now.addingTimeInterval(3600)))
        XCTAssertThrowsError(try SharedSession.decode(Data(#"{"access_token":"a"}"#.utf8)))
    }

    func testAppleNonceHashMatchesSha256Hex() {
        XCTAssertEqual(AppleNonce.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(AppleNonce.random().count, 64)
        XCTAssertNotEqual(AppleNonce.random(), AppleNonce.random())
    }

    func testSessionStoreRoundTrips() throws {
        let store = MemoryStore()
        let service = SharedAccountService(store: store)
        XCTAssertNil(try service.loadSession())
        let session = SharedSession(accessToken: "a", refreshToken: "r", userId: "u", expiresAt: Date(timeIntervalSince1970: 5))
        try service.save(session)
        XCTAssertEqual(try service.loadSession(), session)
        service.clear()
        XCTAssertNil(try service.loadSession())
    }
    func testDebugBaseURLOverrideAcceptsOnlyHTTPS() {
        XCTAssertEqual(APIClient.resolveBaseURL(override: "https://api-staging.quantivita.bryandijkh.com").host, "api-staging.quantivita.bryandijkh.com")
        XCTAssertEqual(APIClient.resolveBaseURL(override: "http://192.168.178.20:18089"), APIClient.productionBaseURL)
        XCTAssertEqual(APIClient.resolveBaseURL(override: "not a url"), APIClient.productionBaseURL)
        XCTAssertEqual(APIClient.resolveBaseURL(override: nil), APIClient.productionBaseURL)
    }

    func testProgressaStatusDecodesSharedAndOlderServers() throws {
        let decode = { (json: String) in try JSONDecoder().decode(ProgressaStatus.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode(#"{"connected":true,"shared":true,"userId":"u1"}"#), ProgressaStatus(connected: true, shared: true))
        XCTAssertEqual(try decode(#"{"connected":true,"userId":"u1"}"#), ProgressaStatus(connected: true, shared: false))
        XCTAssertEqual(try decode(#"{"connected":false}"#), ProgressaStatus(connected: false, shared: false))
    }
}

private final class MemoryStore: AccountDataStore {
    private var data: Data?
    func load() throws -> Data? { data }
    func save(_ data: Data) throws { self.data = data }
    func delete() throws { data = nil }
}
