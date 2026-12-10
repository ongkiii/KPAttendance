import Foundation
import Testing
@testable import KPAttendanceCore

private final class StubESProURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("ESProClient Retry and Error Handling", .serialized)
struct ESProClientRetryTests {
    private func makeClient() -> ESProClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubESProURLProtocol.self]
        return ESProClient(configuration: config, retryDelaysNanoseconds: [1_000_000, 1_000_000])
    }

    @Test("refreshAccessToken attaches ESPro headers and recovers from transient 502s")
    func refreshRecoversFromTransient502AndAttachesHeaders() async throws {
        var attempts = 0
        var seenAuth: String?
        var seenJwtId: String?
        var seenCampus: String?
        var seenJwtType: String?

        StubESProURLProtocol.handler = { req in
            attempts += 1
            seenAuth = req.value(forHTTPHeaderField: "Authorization")
            seenJwtId = req.value(forHTTPHeaderField: "x_jwt_id")
            seenCampus = req.value(forHTTPHeaderField: "__campus_ids")
            seenJwtType = req.value(forHTTPHeaderField: "x_jwt_type")

            let status = attempts < 3 ? 502 : 200
            let body = status == 200
                ? Data(#"{"token":"fresh.jwt.token","refreshToken":"fresh.rt"}"#.utf8)
                : Data("Bad Gateway".utf8)
            let res = HTTPURLResponse(url: req.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (res, body)
        }

        let client = makeClient()
        let updated = try await client.refreshAccessToken(
            session: ESProSession(token: "old.jwt", refreshToken: "old.rt", campusIds: "2,3")
        )

        #expect(attempts == 3)
        #expect(seenAuth == "Bearer old.jwt")
        #expect(seenJwtId == "1")
        #expect(seenCampus == "2,3")
        #expect(seenJwtType == "EMP")
        #expect(updated.token == "fresh.jwt.token")
        #expect(updated.refreshToken == "fresh.rt")
    }

    @Test("refreshAccessToken maps HTTP 400 to sessionExpired")
    func refresh400MapsToSessionExpired() async throws {
        StubESProURLProtocol.handler = { req in
            let res = HTTPURLResponse(url: req.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            let body = Data(#"{"errorCode":0,"errorMsg":"Sorry, something went wrong..","success":false}"#.utf8)
            return (res, body)
        }

        let client = makeClient()
        await #expect(throws: ESProError.sessionExpired) {
            _ = try await client.refreshAccessToken(
                session: ESProSession(token: "old.jwt", refreshToken: "expired.rt")
            )
        }
    }

    @Test("persistent 502 during refresh throws unexpectedResponse and does not mark session expired")
    func persistent502PreservesSession() async throws {
        var attempts = 0
        StubESProURLProtocol.handler = { req in
            attempts += 1
            let res = HTTPURLResponse(url: req.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!
            return (res, Data("Bad Gateway".utf8))
        }

        let client = makeClient()
        do {
            _ = try await client.refreshAccessToken(
                session: ESProSession(token: "old.jwt", refreshToken: "valid.rt")
            )
            Issue.record("Expected persistent 502 error")
        } catch let err as ESProError {
            #expect(attempts == 3)
            #expect(err != .sessionExpired)
            #expect(err.localizedDescription.contains("HTTP 502"))
            #expect(err.localizedDescription.contains("temporarily unavailable"))
        }
    }
}
