import Foundation
import Testing
@testable import TerminatorKit

/// The web app's "Open in the app" links, case by case: the server's `tests/app_link_cases.json`
/// (its 0.75.0), copied into `Resources/` as it is, and its invite links (`terminator://signup`,
/// its 0.76.0). The server checks the links it makes against it; this checks that ``AppLink``
/// opens each on its screen and ``SignupLink`` fills in each invite, and refuses the rest. When the server
/// changes the format it adds cases there and opens an issue here to copy the file again. Never
/// add a case only here: send it to the server's file instead.
@Suite("Open in the app links, as the server makes them")
struct ServerAppLinkTests {
    struct Cases: Decodable {
        struct Link: Decodable, CustomTestStringConvertible {
            var note: String
            var server: String
            var page: String
            var link: String
            var screen: String
            var id: String?

            var testDescription: String { note }
        }

        struct Refused: Decodable, CustomTestStringConvertible {
            var because: String
            var link: String

            var testDescription: String { because }
        }

        struct Invite: Decodable, CustomTestStringConvertible {
            var note: String
            var server: String
            var code: String
            var link: String

            var testDescription: String { note }
        }

        var links: [Link]
        var refused: [Refused]
        var signup: [Invite]
        var signupRefused: [Refused]

        private enum CodingKeys: String, CodingKey {
            case links, refused, signup
            case signupRefused = "signup_refused"
        }
    }

    static let cases: Cases? = {
        // A test fails below if the file is missing or doesn't read.
        guard let url = Bundle.module.url(forResource: "app_link_cases", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Cases.self, from: data)
    }()

    @Test func theServersCasesAreThere() {
        #expect((Self.cases?.links.count ?? 0) >= 6)
        #expect((Self.cases?.refused.count ?? 0) >= 5)
        #expect((Self.cases?.signup.count ?? 0) >= 3)
        #expect((Self.cases?.signupRefused.count ?? 0) >= 4)
    }

    /// The screen and id a page opens, in the file's words.
    static func screen(_ page: ServerPage) -> (String, String?) {
        switch page {
        case let .activity(id): ("activity", id.uuidString.lowercased())
        case let .injury(id): ("injury", id.uuidString.lowercased())
        case let .gear(id): ("gear", id)
        case .measurements: ("measurements", nil)
        case .rotation: ("rotation", nil)
        case .totals: ("totals", nil)
        case .records: ("records", nil)
        }
    }

    @Test("Each link opens its screen, for its server", arguments: cases?.links ?? [])
    func opensItsScreen(_ example: Cases.Link) throws {
        let link = try AppLink(url: #require(URL(string: example.link)))
        let (screen, id) = Self.screen(link.page)
        #expect(screen == example.screen)
        #expect(id == example.id)
        // The page's path is the one "Open on the server" builds, read the other way.
        #expect(link.page.path == example.page)
        #expect(link.isFor(server: try #require(ServerPreset.normalizedURL(example.server))))
    }

    @Test("Each refused link opens nothing", arguments: cases?.refused ?? [])
    func refused(_ example: Cases.Refused) throws {
        #expect(throws: AppLinkError.self) { try AppLink(url: #require(URL(string: example.link))) }
    }

    @Test("Each invite fills in its server and code", arguments: cases?.signup ?? [])
    func invite(_ example: Cases.Invite) throws {
        let invite = try SignupLink(url: #require(URL(string: example.link)))
        #expect(invite.server == ServerPreset.normalizedURL(example.server))
        #expect(invite.code == example.code)
    }

    @Test("Each refused invite opens nothing", arguments: cases?.signupRefused ?? [])
    func refusedInvite(_ example: Cases.Refused) throws {
        #expect(throws: SignupLinkError.self) { try SignupLink(url: #require(URL(string: example.link))) }
    }
}

/// What the cases above don't cover: which server a link is for, and what each refusal says.
@Suite struct AppLinkTests {
    func link(_ server: String, page: String = "totals", version: Int = 1) throws -> AppLink {
        var components = URLComponents(string: "terminator://open")!
        components.queryItems = [
            .init(name: "v", value: "\(version)"), .init(name: "server", value: server), .init(name: "page", value: page)
        ]
        return try AppLink(url: #require(components.url))
    }

    /// The same server, however its address is written: the host's case, a default port, a slash.
    @Test func theSameServerWrittenOtherwise() throws {
        let logged = URL(string: "https://terminator.example.com")!
        #expect(try link("https://Terminator.Example.com/").isFor(server: logged))
        #expect(try link("https://terminator.example.com:443").isFor(server: logged))
        #expect(try link("https://example.com/terminator").isFor(server: URL(string: "https://example.com/terminator/")!))
    }

    /// Another host, scheme, port or sub-path is another server.
    @Test func anotherServer() throws {
        let logged = URL(string: "https://terminator.example.com")!
        #expect(try !link("https://other.example.com").isFor(server: logged))
        #expect(try !link("http://terminator.example.com").isFor(server: logged))
        #expect(try !link("https://terminator.example.com:8443").isFor(server: logged))
        #expect(try !link("https://terminator.example.com/other").isFor(server: logged))
    }

    @Test func eachRefusalSaysWhy() {
        #expect(throws: AppLinkError.newerVersion) { try link("https://terminator.example.com", version: 2) }
        #expect(throws: AppLinkError.noScreen) { try link("https://terminator.example.com", page: "settings") }
        #expect(throws: AppLinkError.notALink) { try link("not a server") }
        #expect(throws: AppLinkError.notALink) { try AppLink(url: URL(string: "terminator://pair?v=1&server=x&code=y")!) }
    }

    /// `web_app` in `GET /client-config` (the server's 0.75.0); a server before it doesn't say.
    @Test func whetherTheServerHasItsWebApp() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(ClientConfig.self, from: Data(#"{"features":{},"web_app":false}"#.utf8)).webApp == false)
        #expect(try decoder.decode(ClientConfig.self, from: Data(#"{"features":{},"web_app":true}"#.utf8)).webApp == true)
        #expect(try decoder.decode(ClientConfig.self, from: Data(#"{"features":{}}"#.utf8)).webApp == nil)
    }
}
