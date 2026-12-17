import Testing

@testable import TerminatorKit

/// Whose default a pair is, tagged as the server's web app tags it.
@Suite("Gear defaults")
struct GearDefaultTests {
    @Test func stravasDefaultIsTheDefaultUntilOneOfYourOwnReplacesIt() {
        #expect(GearDefault.of(isDefault: true, localDefault: false, primary: true) == .strava)
        #expect(GearDefault.of(isDefault: true, localDefault: true, primary: false) == .local)
        #expect(GearDefault.of(isDefault: false, localDefault: false, primary: true) == .stravaReplaced)
        #expect(GearDefault.of(isDefault: false, localDefault: false, primary: nil) == nil)
        #expect(GearDefault.of(isDefault: false, localDefault: false, primary: false) == nil)
    }

    @Test func eachIsTaggedInTheWebAppsWords() {
        #expect(GearDefault.local.tag == "Local default")
        #expect(GearDefault.strava.tag == "Default")
        #expect(GearDefault.stravaReplaced.tag == "Strava default")
    }
}
