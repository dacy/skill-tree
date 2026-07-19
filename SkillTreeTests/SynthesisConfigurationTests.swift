import Foundation
import Testing
@testable import SkillTree

/// Endpoint resolution and feature availability. Tests build in Debug, so
/// the `#if DEBUG` override/mock branches are active here — exactly the
/// configuration the DEBUG settings card drives.
@Suite struct SynthesisConfigurationTests {

    /// Isolated defaults per test — nothing leaks into .standard.
    private func ephemeralDefaults() -> UserDefaults {
        let name = "synthesis-config-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func endpointReadsTheInfoPlistKey() {
        let defaults = ephemeralDefaults()
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"],
            defaults: defaults)?.absoluteString == "https://proxy.example.com")
        // Unset, empty, and junk values all mean "unconfigured".
        #expect(SynthesisConfiguration.endpoint(info: nil, defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(info: [:], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": ""], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "   "], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "ftp://nope.example"], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "not a url"], defaults: defaults) == nil)
    }

    @Test func debugOverrideWinsOverInfoPlist() {
        let defaults = ephemeralDefaults()
        defaults.set("http://localhost:8787", forKey: SynthesisConfiguration.endpointOverrideKey)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"],
            defaults: defaults)?.absoluteString == "http://localhost:8787")
        // An empty override falls back to the plist value.
        defaults.set("  ", forKey: SynthesisConfiguration.endpointOverrideKey)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"],
            defaults: defaults)?.absoluteString == "https://proxy.example.com")
    }

    /// The load-bearing hidden-entirely rule: no endpoint + no mock = the Pro
    /// synthesis UI does not exist, so there is no dead-end button and no
    /// paywall for a feature that can't run.
    @Test func unconfiguredMeansUnavailableAndNoClient() {
        let defaults = ephemeralDefaults()
        #expect(!SynthesisConfiguration.isAvailable(info: nil, defaults: defaults))
        #expect(SynthesisConfiguration.makeClient(
            authToken: { nil }, info: nil, defaults: defaults) == nil)
    }

    @Test func configuredEndpointMakesAClientWithThatBase() throws {
        let defaults = ephemeralDefaults()
        let info = ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"]
        #expect(SynthesisConfiguration.isAvailable(info: info, defaults: defaults))
        let client = try #require(SynthesisConfiguration.makeClient(
            authToken: { "jws" }, info: info, defaults: defaults))
        #expect(client.endpoint.absoluteString == "https://proxy.example.com")
        #expect(client.authToken() == "jws")
    }

    @Test func mockToggleMakesTheFeatureAvailableWithoutAnEndpoint() {
        let defaults = ephemeralDefaults()
        #expect(!SynthesisConfiguration.isMockEnabled(defaults: defaults))
        defaults.set(true, forKey: SynthesisConfiguration.mockEnabledKey)
        #expect(SynthesisConfiguration.isMockEnabled(defaults: defaults))
        #expect(SynthesisConfiguration.isAvailable(info: nil, defaults: defaults))
    }
}
