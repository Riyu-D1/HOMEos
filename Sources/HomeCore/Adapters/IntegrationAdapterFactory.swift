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
        credentialStore: any CredentialStore
    ) throws -> any IntegrationAdapter {
        switch instance.kind {
        case .tapo:
            return TapoAdapter(instance: instance, credentialStore: credentialStore)
        case .hive:
            return HiveAdapter(instance: instance, credentialStore: credentialStore)
        case .ring:
            return RingAdapter(instance: instance, credentialStore: credentialStore)
        case .homeAssistant, .ringBridge:
            throw HomeCoreError.unsupported("\(instance.kind.rawValue) is not implemented")
        }
    }

    private static func defaultDisplayName(for kind: IntegrationKind) -> String {
        switch kind {
        case .tapo: return "Tapo"
        case .hive: return "Hive"
        case .ring: return "Ring"
        case .homeAssistant: return "Home Assistant"
        case .ringBridge: return "Ring Bridge"
        }
    }
}
