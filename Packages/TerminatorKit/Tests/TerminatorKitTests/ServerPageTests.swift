import Foundation
import Testing
@testable import TerminatorKit

@Suite struct ServerPageTests {
    let server = URL(string: "https://terminator.example.com")!

    /// Each page at the path the server's web app serves it at.
    @Test func eachPageIsAtTheWebAppsPath() {
        let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        #expect(ServerPage.activity(id).url(server: server).absoluteString
            == "https://terminator.example.com/activities/6f9619ff-8b86-d011-b42d-00c04fc964ff")
        #expect(ServerPage.injury(id).url(server: server).absoluteString
            == "https://terminator.example.com/injuries/6f9619ff-8b86-d011-b42d-00c04fc964ff")
        #expect(ServerPage.gear("g123").url(server: server).absoluteString == "https://terminator.example.com/gear/g123")
        #expect(ServerPage.measurements.url(server: server).absoluteString == "https://terminator.example.com/measurements")
        #expect(ServerPage.rotation.url(server: server).absoluteString == "https://terminator.example.com/rotation")
        #expect(ServerPage.totals.url(server: server).absoluteString == "https://terminator.example.com/totals")
        #expect(ServerPage.records.url(server: server).absoluteString == "https://terminator.example.com/records")
    }

    /// A server behind a proxy's sub-path keeps it, with or without a slash at its end.
    @Test func aServersOwnPathIsKept() {
        for address in ["https://example.com/terminator", "https://example.com/terminator/"] {
            #expect(ServerPage.totals.url(server: URL(string: address)!).absoluteString == "https://example.com/terminator/totals")
        }
        #expect(ServerPage.rotation.url(server: URL(string: "http://192.0.2.10:8000")!).absoluteString
            == "http://192.0.2.10:8000/rotation")
    }

    /// A gear id is Strava's, so its characters are escaped rather than read as a path.
    @Test func aGearIdIsEscaped() {
        #expect(ServerPage.gear("b 12?x").url(server: server).absoluteString == "https://terminator.example.com/gear/b%2012%3Fx")
    }
}
