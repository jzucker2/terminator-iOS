import SwiftUI
import TerminatorKit

/// "Open on the server": the page of the server's web app for what's shown, in Safari. Safari
/// keeps the web app's own login, so only the first one may ask to log in. Shows nothing while
/// logged out, when the server has no web app (`web_app`, its 0.75.0), or for a page the server
/// has no address for yet (an injury not sent). In a toolbar it shows as its icon.
struct OpenOnServerLink: View {
    @Environment(AppModel.self) private var model
    let page: ServerPage?

    var body: some View {
        if let server = model.serverURL, model.serverHasWebApp, let page {
            // A plain https link: SwiftUI hands it to the system, which opens it in Safari.
            Link(destination: page.url(server: server)) {
                Label("Open on the server", systemImage: "safari")
            }
            .accessibilityIdentifier("openOnServer")
        }
    }
}
