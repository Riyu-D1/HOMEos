import Foundation

public enum IntegrationAdapterFactory {
    public static func canonicalInstanceID(for kind: IntegrationKind) -> IntegrationID {
        IntegrationID(rawValue: "\(kind.rawValue).main")
    }

    public static func makeInstance(
        kind: IntegrationKind,
        displayName: String? = nil,
        isEnabled: Bool = true,
        config: [String: String] = [:]
    ) -> IntegrationInstance {
        IntegrationInstance(
            id: canonicalInstanceID(for: kind),
            kind: kind,
            displayName: displayName ?? defaultDisplayName(for: kind),
            isEnabled: isEnabled,
            config: config
        )
    }

    public static func makeAdapter(
        for instance: IntegrationInstance,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) throws -> any IntegrationAdapter {
        switch instance.kind {
        case .tapo:
            return TapoAdapter(instance: instance, credentialStore: credentialStore, httpClient: httpClient)
        case .hive:
            return HiveAdapter(instance: instance, credentialStore: credentialStore, httpClient: httpClient)
        case .ring:
            return RingAdapter(instance: instance, credentialStore: credentialStore, httpClient: httpClient)
        }
    }

    private static func defaultDisplayName(for kind: IntegrationKind) -> String {
        switch kind {
        case .tapo: return "Tapo"
        case .hive: return "Hive"
        case .ring: return "Ring"
        }
    }
}
