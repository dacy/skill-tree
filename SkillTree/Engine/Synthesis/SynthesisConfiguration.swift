import Foundation

/// Where synthesis runs against ([E-decision]): the endpoint comes from the
/// Info.plist `SYNTHESIS_ENDPOINT` key (empty in release until the proxy
/// exists), with a DEBUG-only override + fixture-mock toggle surfaced in the
/// Profile settings card. **When no endpoint is configured and no DEBUG mock
/// is active, Pro synthesis UI is hidden entirely** — no dead-end buttons;
/// the paywall itself only appears when the feature can actually run.
enum SynthesisConfiguration {
    static let endpointInfoKey = "SYNTHESIS_ENDPOINT"
    /// UserDefaults keys shared with the `@AppStorage` fields in the DEBUG
    /// settings card (Task 4), so the card and this resolver always agree.
    static let endpointOverrideKey = "synthesis.endpointOverride"
    static let mockEnabledKey = "synthesis.mockEnabled"

    /// The configured endpoint, DEBUG override winning over Info.plist.
    /// nil = unconfigured (empty strings and non-http(s) values included).
    static func endpoint(
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) -> URL? {
        #if DEBUG
        if let url = normalized(defaults.string(forKey: endpointOverrideKey)) { return url }
        #endif
        return normalized(info?[endpointInfoKey] as? String)
    }

    static func isMockEnabled(defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        return defaults.bool(forKey: mockEnabledKey)
        #else
        return false
        #endif
    }

    /// Whether Pro synthesis UI shows at all (Global Constraints: hidden
    /// entirely when the feature can't run).
    static func isAvailable(
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) -> Bool {
        endpoint(info: info, defaults: defaults) != nil || isMockEnabled(defaults: defaults)
    }

    /// A ready client for the current configuration, or nil when synthesis
    /// can't run. When the DEBUG mock is enabled, the *production* client is
    /// returned with the fixture transport plugged in — mock runs exercise
    /// the same encode → transport → decode pipeline (design §4).
    static func makeClient(
        authToken: @escaping () -> String?,
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) -> SynthesisClient? {
        #if DEBUG
        if isMockEnabled(defaults: defaults) {
            return SynthesisClient(
                endpoint: endpoint(info: info, defaults: defaults) ?? MockSynthesisBackend.mockEndpoint,
                authToken: authToken,
                transport: MockSynthesisBackend.transport())
        }
        #endif
        guard let endpoint = endpoint(info: info, defaults: defaults) else { return nil }
        return SynthesisClient(endpoint: endpoint, authToken: authToken)
    }

    private static func normalized(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }
}
