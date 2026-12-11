import Foundation
import Testing
@testable import HomeCore

#if canImport(Security)
import Security

struct KeychainCredentialStoreTests {
    @Test func keychainRoundTripsUpdatesAndDeletesSecrets() async throws {
        let service = "ai.homeos.tests.\(UUID().uuidString)"
        let store = KeychainCredentialStore(service: service)
        let key = CredentialKey(rawValue: "test.\(UUID().uuidString)")
        #expect(try await store.secret(for: key) == nil)
        try await store.setSecret(Data("first".utf8), for: key)
        #expect(try await store.secret(for: key) == Data("first".utf8))
        try await store.setSecret(Data("second".utf8), for: key)
        #expect(try await store.secret(for: key) == Data("second".utf8))
        try await store.setSecret(nil, for: key)
        #expect(try await store.secret(for: key) == nil)
    }

    @Test func keychainGeneratesSecurityFrameworkRSAKeys() throws {
        let keyPair = try TapoRSAKeyPair.generate(bits: 1024)
        #expect(try keyPair.publicKeyPKCS1DER().count > 100)
    }
}
#endif
