import XCTest
@testable import ProgressaNative

final class SocialFeedContractTests: XCTestCase {
    private var session: URLSession!

    override func setUp() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SocialFeedURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    override func tearDown() {
        SocialFeedURLProtocol.handler = nil
        session.invalidateAndCancel()
    }

    private func client(_ handler: @escaping (String, [String: Any]) throws -> (Int, String)) -> SocialClient {
        SocialFeedURLProtocol.handler = { request in
            let path = request.url?.path.replacingOccurrences(of: "/rest/v1/", with: "") ?? ""
            let (status, json) = try handler("\(request.httpMethod ?? "") \(path)", Self.body(of: request))
            return (status, Data(json.utf8))
        }
        return SocialClient(baseURL: URL(string: "https://social.test")!, urlSession: session, anonKey: "anon")
    }
    private let auth = ProgressaSession(accessToken: "access", refreshToken: "refresh", userId: "me", expiresAt: .distantFuture)

    /// An old post about a run stays readable: numbers, and no map.
    func testFeedReadsAuthorPhotoAndOldCardioSnapshot() async throws {
        let client = client { call, body in
            XCTAssertEqual(call, "POST rpc/social_feed")
            XCTAssertEqual(body["p_mode"] as? String, "following")
            XCTAssertNil(body["p_before"])
            return (200, #"[{"id":"post-1","author_id":"user-1","type":"workout_share","visibility":"public","created_at":"2026-06-20T07:00:00.123456+00:00","photo_path":"user-1/a.jpg","author_name":"Alex","author_handle":"alex","author_avatar_path":"user-1/avatar.jpg","workout_id":"workout-1","workout_title":"Morning Run","like_count":2,"viewer_has_liked":true,"comments_count":1,"hidden":false,"workout_snapshot":{"activity_type":"Running","duration_secs":1800,"distance_m":5200,"calories":340,"avg_heart_rate":148,"route_points":[{"lat":52.1,"lng":4.3},{"lat":52.2,"lng":4.4}]}}]"#)
        }
        let posts = try await client.feed(.following, after: nil, offset: 0, session: auth)
        let post = try XCTUnwrap(posts.first)
        XCTAssertEqual(post.authorName, "Alex")
        XCTAssertEqual(post.avatarPath, "user-1/avatar.jpg")
        XCTAssertEqual(post.photoPath, "user-1/a.jpg")
        XCTAssertTrue(post.isLiked)
        XCTAssertFalse(post.isHidden)
        XCTAssertEqual(post.workoutShare?.activityType, "Running")
        XCTAssertEqual(post.workoutShare?.distanceMeters, 5_200)
        XCTAssertTrue(post.workoutShare?.isCardio == true)
    }

    func testNextPageUsesTheExactServerTime() async throws {
        let last = SocialPost(id: "p9", authorId: "a", visibility: "public", createdAt: .now, cursor: "2026-06-20T07:00:00.123456+00:00", authorName: "A", type: "post", likeCount: 0, commentsCount: 0)
        let client = client { _, body in
            if body["p_mode"] as? String == "popular" {
                XCTAssertEqual(body["p_offset"] as? Int, 20)
                XCTAssertNil(body["p_before"])
            } else {
                XCTAssertEqual(body["p_before"] as? String, "2026-06-20T07:00:00.123456+00:00")
                XCTAssertEqual(body["p_before_id"] as? String, "p9")
            }
            return (200, "[]")
        }
        _ = try await client.feed(.recent, after: last, offset: 20, session: auth)
        _ = try await client.feed(.popular, after: last, offset: 20, session: auth)
    }

    func testStrengthSnapshotAsAListOrAsText() async throws {
        let list = #"[{"exercise_name":"Bench Press","sets":[{"weight_kg":80,"reps":8},{"weight_kg":85,"reps":6}]}]"#
        let text = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
        for snapshot in [list, text] {
            let client = client { _, _ in
                (200, #"[{"id":"p","author_id":"u","type":"workout_share","visibility":"public","created_at":"2026-06-20T07:00:00+00:00","workout_title":"Push Day","workout_snapshot":\#(snapshot)}]"#)
            }
            let posts = try await client.profilePosts("u", after: nil, session: auth)
            XCTAssertEqual(posts.first?.workoutShare?.groups.first?.exerciseName, "Bench Press")
            XCTAssertEqual(posts.first?.workoutShare?.totalSets, 2)
            XCTAssertFalse(posts.first?.workoutShare?.isCardio == true)
        }
    }

    func testAMissingPostAndAnEmptyAnswer() async throws {
        let client = client { call, _ in call == "POST rpc/social_post" ? (200, "null") : (204, "") }
        let post = try await client.post("gone", session: auth)
        XCTAssertNil(post)
        try await client.setBlocked(true, userId: "u", session: auth)
    }

    func testPersonAndProfile() async throws {
        let client = client { call, body in
            XCTAssertEqual(call, "POST rpc/social_profile")
            XCTAssertEqual(body["p_handle"] as? String, "robin")
            return (200, #"{"user_id":"u","full_name":"Robin","handle":"robin","avatar_path":null,"profile_visibility":"private","follow_status":"requested","follows_me":"accepted","is_friend":false,"muted":true,"blocked":false,"can_view":false,"followers_count":3,"following_count":4}"#)
        }
        let found = try await client.profile(userId: nil, handle: "robin", session: auth)
        let profile = try XCTUnwrap(found)
        XCTAssertEqual(profile.person, SocialPerson(userId: "u", fullName: "Robin", handle: "robin", isPrivate: true, follow: .requested, followsMe: .accepted, isMuted: true))
        XCTAssertFalse(profile.canView)
        XCTAssertEqual(profile.followers, 3)
    }

    func testOnlyOurOwnRulesAreShownToTheUser() async throws {
        var client = client { _, _ in (400, #"{"code":"P0001","message":"This is no longer there"}"#) }
        do { try await client.report(kind: "post", id: "p", reason: .spam, details: "", session: auth); XCTFail("Expected a refusal") }
        catch { XCTAssertEqual((error as? SocialRefusal)?.errorDescription, "This is no longer there") }
        client = self.client { _, _ in (400, #"{"code":"23514","message":"violates check constraint"}"#) }
        do { try await client.report(kind: "post", id: "p", reason: .spam, details: "", session: auth); XCTFail("Expected an error") }
        catch { XCTAssertNil(error as? SocialRefusal) }
    }

    private static func body(of request: URLRequest) -> [String: Any] {
        guard let stream = request.httpBodyStream else { return [:] }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

private final class SocialFeedURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try XCTUnwrap(Self.handler)(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["content-type": "application/json"]
            )!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
