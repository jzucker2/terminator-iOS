import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Invite someone's QR code (who's offered it: `AppModelTests+StravaSync`).
@MainActor
struct InviteViewTests {
    @Test func theLinkBecomesAQRCode() throws {
        let link = try #require(URL(string: "terminator://signup?v=1&server=http%3A%2F%2Flocalhost%3A8847&code=inv_c2FtcGxl"))
        let image = try #require(InviteView.qrCode(for: link))
        #expect(image.size.width > 20 && image.size.width == image.size.height)
    }

    @Test func shareSendsTheLinkAndTheCode() throws {
        let link = try #require(URL(string: "terminator://signup?v=1&server=https%3A%2F%2Fterminator.example.com&code=inv_c2FtcGxl"))
        let invite = CreatedInvite(code: "inv_c2FtcGxl", link: link, expiresAt: .now + 7 * 86_400)
        let text = InviteView.message(for: invite, webApp: true)
        #expect(text.hasPrefix("You're invited to Terminator on terminator.example.com."))
        #expect(text.contains(link.absoluteString))
        #expect(text.contains("Or sign up at https://terminator.example.com/register with the invite code inv_c2FtcGxl."))
        // Without its web app, the code goes in the app's own sign-up.
        let noWeb = InviteView.message(for: invite, webApp: false)
        #expect(noWeb.contains("Or tap Create an account in the app and enter the invite code inv_c2FtcGxl."))
        #expect(!noWeb.contains("/register"))
    }
}
