import Foundation
import Testing
@testable import TerminatorKit

@Suite("Logging in with a QR code")
struct PairingTests {
    private func link(_ text: String) throws -> PairingLink {
        try PairingLink(url: try #require(URL(string: text)))
    }

    @Test func readsTheServersLink() throws {
        let pairing = try link("terminator://pair?v=1&server=https%3A%2F%2Fterminator.example.com&code=K7Q2-M9XD-4TPA")
        #expect(pairing.server.absoluteString == "https://terminator.example.com")
        #expect(pairing.code == "K7Q2-M9XD-4TPA")
    }

    @Test("Codes in any case, with or without spaces and dashes", arguments: [
        "K7Q2-M9XD-4TPA", "k7q2m9xd4tpa", "K7Q2 M9XD 4TPA", " k7q2-m9xd-4tpa "
    ])
    func normalizesCodes(typed: String) {
        #expect(PairingLink.normalizedCode(typed) == "K7Q2-M9XD-4TPA")
    }

    @Test("Not codes", arguments: ["K7Q2-M9XD-4TP", "K7Q2-M9XD-4TPAX", "K7Q2-M9XD-4TPI", "OOOO-LLLL-UUUU", ""])
    func refusesWhatCantBeACode(typed: String) {
        #expect(PairingLink.normalizedCode(typed) == nil)
    }

    @Test func refusesALinkFromANewerServer() {
        #expect(throws: PairingLinkError.newerVersion) {
            try link("terminator://pair?v=2&server=https%3A%2F%2Fterminator.example.com&code=K7Q2-M9XD-4TPA")
        }
    }

    @Test("A missing or garbled version is a broken link, not a newer server", arguments: [
        "terminator://pair?server=https%3A%2F%2Fterminator.example.com&code=K7Q2-M9XD-4TPA",
        "terminator://pair?v=one&server=https%3A%2F%2Fterminator.example.com&code=K7Q2-M9XD-4TPA",
        "terminator://pair?v=0&server=https%3A%2F%2Fterminator.example.com&code=K7Q2-M9XD-4TPA"
    ])
    func refusesBrokenVersions(text: String) {
        #expect(throws: PairingLinkError.notALoginCode) { try link(text) }
    }

    @Test func refusesOtherLinksAndBadAddresses() {
        #expect(throws: PairingLinkError.notALoginCode) { try link("https://terminator.example.com/pair?v=1") }
        #expect(throws: PairingLinkError.badServer) {
            try link("terminator://pair?v=1&server=ftp%3A%2F%2Fexample.com&code=K7Q2-M9XD-4TPA")
        }
        #expect(throws: PairingLinkError.badCode) {
            try link("terminator://pair?v=1&server=https%3A%2F%2Fterminator.example.com&code=nope")
        }
    }

    @Test func aTypedCodeUsesTheServerAsTheLoginScreenReadsIt() throws {
        let pairing = try PairingLink(server: "terminator.example.com/", code: "k7q2m9xd4tpa")
        #expect(pairing.server.absoluteString == "https://terminator.example.com")
    }

    @Test func aCodeLogsInOnce() async throws {
        let server = FakeTerminatorServer()
        let credentials = InMemoryCredentialStore()
        let api = APIClient(transport: server, credentials: credentials)
        let device = DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        let pairing = try PairingLink(server: "http://localhost:8847", code: FakeTerminatorServer.samplePairingCode)

        let login = try await api.logIn(pairing: pairing, device: device)
        #expect(login.email == nil)
        #expect(login.deviceID != nil)
        #expect(credentials.load() == login)
        #expect(try await api.send(API.me()).email == "ada@example.com")  // the login works

        await #expect(throws: APIError.unauthorized) {
            try await api.logIn(pairing: pairing, device: device)  // used: 401
        }
    }
}
