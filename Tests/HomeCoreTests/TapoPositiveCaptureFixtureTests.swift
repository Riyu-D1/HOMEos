import Foundation
import Testing
@testable import HomeCore

private struct TapoPositiveKlapFixture: Decodable {
    struct CaptureWindow: Decodable {
        let first: String
        let last: String
    }

    struct Entry: Decodable {
        let index: Int
        let method: String
        let path: String
        let queryKeys: [String]
        let statusCode: Int
        let requestBytes: Int
        let responseBytes: Int
        let requestCookieRedacted: Bool
        let responseSessionCookieRedacted: Bool
        let responseServer: String?
        let responseContentType: String?
    }

    let schemaVersion: Int
    let kind: String
    let capturedAtUtc: CaptureWindow
    let sourceSha256: String
    let sanitization: [String]
    let entries: [Entry]
}

struct TapoPositiveCaptureFixtureTests {
    @Test func positiveKlapTranscriptFixtureContainsNoRawIdentifiersOrPayloads() throws {
        let url = try #require(Bundle.module.url(
            forResource: "tapo-positive-klap-v2-transcript-sanitized",
            withExtension: "json",
            subdirectory: "Fixtures/tapo"
        ))
        let text = try String(contentsOf: url, encoding: .utf8)

        #expect(!text.contains("<binary"))
        #expect(!text.contains("TP_SESSIONID"))
        #expect(!text.contains("redacted-ip"))
        #expect(text.range(of: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: [.regularExpression, .caseInsensitive]) == nil)
        #expect(text.range(of: #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, options: .regularExpression) == nil)
        #expect(text.range(of: #"\b(?:[0-9A-F]{2}[:-]){5}[0-9A-F]{2}\b"#, options: [.regularExpression, .caseInsensitive]) == nil)
    }

    @Test func positiveKlapTranscriptFixtureMatchesSuccessfulRealTransportShape() throws {
        let fixture = try loadPositiveKlapFixture()

        #expect(fixture.schemaVersion == 1)
        #expect(fixture.kind == "tapo-positive-klap-v2-transcript")
        #expect(fixture.capturedAtUtc.first <= fixture.capturedAtUtc.last)
        #expect(fixture.sourceSha256.count == 64)
        #expect(!fixture.sanitization.isEmpty)
        #expect(fixture.entries.count == 20)
        #expect(fixture.entries.allSatisfy { $0.method == "POST" && $0.statusCode == 200 })

        let sessionStarts = fixture.entries.filter { $0.path == "/app/handshake1" }.map(\.index)
        #expect(sessionStarts == [1, 5, 8, 11, 15, 18])

        for (offset, start) in sessionStarts.enumerated() {
            let end = offset + 1 < sessionStarts.count ? sessionStarts[offset + 1] : fixture.entries.count + 1
            let session = fixture.entries.filter { $0.index >= start && $0.index < end }
            #expect(session.count == 3 || session.count == 4)

            let handshake1 = try #require(session.first)
            #expect(handshake1.path == "/app/handshake1")
            #expect(handshake1.queryKeys.isEmpty)
            #expect(handshake1.requestBytes == 16)
            #expect(handshake1.responseBytes == 48)
            #expect(!handshake1.requestCookieRedacted)
            #expect(handshake1.responseSessionCookieRedacted)

            let handshake2 = try #require(session.dropFirst().first)
            #expect(handshake2.path == "/app/handshake2")
            #expect(handshake2.queryKeys.isEmpty)
            #expect(handshake2.requestBytes == 32)
            #expect(handshake2.responseBytes == 0)
            #expect(handshake2.requestCookieRedacted)
            #expect(!handshake2.responseSessionCookieRedacted)

            let encryptedRequests = session.dropFirst(2)
            #expect(!encryptedRequests.isEmpty)
            #expect(encryptedRequests.allSatisfy { entry in
                entry.path == "/app/request"
                    && entry.queryKeys == ["seq"]
                    && entry.requestCookieRedacted
                    && !entry.responseSessionCookieRedacted
                    && (entry.requestBytes - 32) % 16 == 0
                    && (entry.responseBytes - 32) % 16 == 0
            })
        }

        let encryptedEntries = fixture.entries.filter { $0.path == "/app/request" }
        #expect(Set(encryptedEntries.map(\.requestBytes)) == Set([192, 224]))
        #expect(Set(encryptedEntries.map(\.responseBytes)) == Set([544, 1504, 2032, 2144]))
        #expect(fixture.entries.allSatisfy { $0.responseServer == "SHIP 2.0" && $0.responseContentType == "text/html" })
    }

    private func loadPositiveKlapFixture() throws -> TapoPositiveKlapFixture {
        let url = try #require(Bundle.module.url(
            forResource: "tapo-positive-klap-v2-transcript-sanitized",
            withExtension: "json",
            subdirectory: "Fixtures/tapo"
        ))
        return try JSONDecoder().decode(TapoPositiveKlapFixture.self, from: Data(contentsOf: url))
    }
}
