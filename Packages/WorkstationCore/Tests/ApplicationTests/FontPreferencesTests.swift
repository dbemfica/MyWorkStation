import Foundation
import Testing
@testable import Application

@Suite("Preferências de fonte")
struct FontPreferencesTests {
    @Test func defaultsKeepCurrentAppearance() {
        let font = FontPreferences()
        #expect(font.family == .system)
        #expect(font.sizeOffset == 0)
        #expect(font.lineSpacing == .standard)
        #expect(font.pointSize(base: 14) == 14)
        #expect(Preferences().font == FontPreferences())
    }

    @Test func sizeOffsetIsAppliedToBaseSize() {
        var font = FontPreferences()
        font.sizeOffset = 3
        #expect(font.pointSize(base: 14) == 17)
        font.sizeOffset = -2
        #expect(font.pointSize(base: 11) == 9)
    }

    @Test func sizeTitleMarksTheDefault() {
        #expect(FontPreferences.sizeTitle(offset: 0, base: 14) == "14 pt (padrão)")
        #expect(FontPreferences.sizeTitle(offset: 2, base: 14) == "16 pt")
        #expect(FontPreferences.sizeTitle(offset: -2, base: 14) == "12 pt")
    }

    @Test func sizeOffsetIsClampedToSupportedRange() {
        var font = FontPreferences()
        font.sizeOffset = 99
        #expect(font.pointSize(base: 14) == 14 + Double(FontPreferences.sizeOffsetRange.upperBound))
        font.sizeOffset = -99
        #expect(font.pointSize(base: 14) == 14 + Double(FontPreferences.sizeOffsetRange.lowerBound))
    }

    @Test func lineSpacingAddsPointsAndStandardAddsNothing() {
        #expect(LineSpacingChoice.standard.extraPoints == 0)
        #expect(LineSpacingChoice.relaxed.extraPoints == 3)
        #expect(LineSpacingChoice.spacious.extraPoints == 6)
    }

    @Test func roundTripsCustomChoices() throws {
        var prefs = Preferences()
        prefs.font = FontPreferences(family: .monospaced, sizeOffset: 4, lineSpacing: .relaxed)
        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(Preferences.self, from: data)
        #expect(decoded.font == FontPreferences(family: .monospaced, sizeOffset: 4, lineSpacing: .relaxed))
    }

    @Test func preferencesWithoutFontKeyUseDefaults() throws {
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data("{\"dictationLocale\":\"en-US\"}".utf8))
        #expect(decoded.font == FontPreferences())
        #expect(decoded.dictationLocale == "en-US")
    }

    @Test func unknownFamilyFallsBackToSystemWithoutLosingOtherPreferences() throws {
        let json = "{\"dictationLocale\":\"en-US\",\"font\":{\"family\":\"comicSans\",\"sizeOffset\":2,\"lineSpacing\":\"relaxed\"}}"
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        #expect(decoded.font.family == .system)
        #expect(decoded.font.sizeOffset == 2)
        #expect(decoded.font.lineSpacing == .relaxed)
        #expect(decoded.dictationLocale == "en-US")
    }

    @Test func storedOutOfRangeSizeIsClampedOnDecode() throws {
        let json = "{\"font\":{\"sizeOffset\":50}}"
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        #expect(decoded.font.sizeOffset == FontPreferences.sizeOffsetRange.upperBound)
    }

    @Test func familyChoicesCoverTheOptionsOffered() {
        #expect(FontFamilyChoice.allCases == [.system, .rounded, .serif, .monospaced])
        #expect(LineSpacingChoice.allCases == [.standard, .relaxed, .spacious])
    }
}
