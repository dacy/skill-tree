import Foundation
import Testing
@testable import SkillTree

@Suite struct UserProfileCodingTests {
    @Test func oldProfileJSONWithoutFlagDecodesToEnabled() throws {
        let json = """
        {"name":"Chun","focusDomainIds":["music"],"onboarded":true,"joinedAt":"2026-01-01T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let profile = try decoder.decode(UserProfile.self, from: Data(json.utf8))
        #expect(profile.useLLMInterpreter == true)
        #expect(profile.name == "Chun")
        #expect(profile.focusDomainIds == ["music"])
    }

    @Test func flagRoundTripsThroughCoding() throws {
        var profile = UserProfile.new
        profile.useLLMInterpreter = false
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(UserProfile.self, from: encoder.encode(profile))
        #expect(decoded.useLLMInterpreter == false)
    }

    @Test func newProfilesDefaultToEnabled() {
        #expect(UserProfile.new.useLLMInterpreter == true)
    }
}
