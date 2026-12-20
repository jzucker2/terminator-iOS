import CoreImage.CIFilterBuiltins
import SwiftUI
import TerminatorKit

/// Settings › Invite someone, for the server's admins: makes an invite to sign up
/// (`POST /admin/invites`, lasting the server's default 7 days) and shows it as the server's
/// Admin › Invites does: a QR code to scan, the link to share, and the code. The server shows a
/// code only once (it keeps just a hash), so the app keeps the last invite (``AppModel/invite``)
/// until the next one is made or the admin logs out. Listing and withdrawing invites stay on the server.
struct InviteView: View {
    @Environment(AppModel.self) private var model
    /// The invite's QR code, drawn once for each invite rather than at each redraw.
    @State private var qrCode: UIImage?

    private var invite: CreatedInvite? { model.invite.made }

    /// To the server's admins only (`GET /users/me`'s `is_superuser`): the server refuses anyone
    /// else an invite.
    static func isShown(for profile: CachedProfile?) -> Bool {
        profile?.isSuperuser == true
    }

    var body: some View {
        Form {
            if let invite {
                Section {
                    if let qrCode {
                        Image(uiImage: qrCode)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 240)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("The invite's QR code")
                    }
                    ShareLink("Share the invite", item: Self.message(for: invite, webApp: model.serverHasWebApp))
                        .accessibilityIdentifier("invite.share")
                    LabeledContent("Code") {
                        Text(invite.code).textSelection(.enabled).monospaced()
                    }
                    .accessibilityIdentifier("invite.code")
                } footer: {
                    Text("Share sends a message with the link and the code, by text, email or AirDrop. Scanned with "
                        + "the iPhone's camera or the app, or tapped, the link opens sign-up with this server and the code "
                        + "filled in. It works once, until "
                        + "\(invite.expiresAt.formatted(date: .abbreviated, time: .shortened)). "
                        + "The server won't show this code again; it stays here until you make another or log out. "
                        + "The server's Admin › Invites lists invites and can withdraw one.")
                }
            }
            Section {
                Button(invite == nil ? "Make an invite" : "Make another") { Task { await model.makeInvite() } }
                    .disabled(model.invite.making || model.isOffline)
                    .accessibilityIdentifier("invite.make")
            } footer: {
                if invite == nil {
                    Text("An invite lets one person make an account on this server, even when its sign-ups "
                        + "are by invite only.")
                }
            }
            if let error = model.invite.error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Invite someone")
        .task(id: invite?.code) {
            qrCode = invite.flatMap { Self.qrCode(for: $0.link) }
        }
    }

    /// What Share sends, in a text or an email: the link, which opens sign-up in the app, and the
    /// code, for the server's web sign-up page (when it has its web app) or the app's sign-up
    /// typed in, since a `terminator://` link isn't tappable everywhere.
    static func message(for invite: CreatedInvite, webApp: Bool) -> String {
        let server = (try? SignupLink(url: invite.link))?.server
        let until = invite.expiresAt.formatted(date: .abbreviated, time: .omitted)
        var lines = ["You're invited to Terminator\(server?.host().map { " on \($0)" } ?? "")."]
        lines.append("With the Terminator app on your iPhone or iPad, open this link to sign up: \(invite.link.absoluteString)")
        if webApp, let server {
            lines.append("Or sign up at \(server.appending(path: "register").absoluteString) with the invite code \(invite.code).")
        } else {
            lines.append("Or tap Create an account in the app and enter the invite code \(invite.code).")
        }
        lines.append("It works once, until \(until).")
        return lines.joined(separator: "\n\n")
    }

    /// The link as a QR code, as small as it can be: the view scales it up without smoothing.
    static func qrCode(for link: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage,
              let cgImage = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
