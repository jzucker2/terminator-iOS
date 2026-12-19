import SwiftUI
import TerminatorKit

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .launching:
                ProgressView()
                    .controlSize(.large)
            case .loggedOut:
                LoginView()
                    .transition(.opacity)
            case .loggedIn:
                MainTabView()
                    .transition(.opacity)
            }
        }
        // The screens read the model's cache, which is replaced when the saved data starts over
        // or opens after the phone's first unlock: they're made again on the new one, so no query
        // keeps reading the old. Only the screens: the alerts below stay outside, since an id on
        // what presents an alert at launch stops it showing.
        .modelContainer(model.container)
        .id(model.containerGeneration)
        .animation(.default, value: model.phase)
        .alert(
            model.noticeTitle,
            isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
        .alert("Saved data can't be opened", isPresented: Binding(
            get: { model.storeCouldNotOpen }, set: { if !$0 { model.storeCouldNotOpen = false } }
        )) {
            Button("Start Over", role: .destructive) {
                Task { await model.startOverWithNewSavedData() }
            }
            .accessibilityIdentifier("store.startOver")
            Button("Not Now", role: .cancel) {}
        } message: {
            Text(
                "Terminator couldn't open its saved data, so nothing is kept after you close it. "
                    + "Start over to save again: your activities come back from the server, "
                    + "but changes that weren't sent yet can't be recovered."
            )
        }
    }
}

struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // Tabs on iPhone; a sidebar on iPad and Mac, which the user can switch to tabs.
        TabView(selection: $model.selectedTab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                HomeView()
            }
            Tab("Activities", systemImage: "figure.run", value: AppTab.activities) {
                ActivitiesView()
            }
            Tab("Health", systemImage: "heart.text.square", value: AppTab.health) {
                HealthView()
            }
            Tab("Profile", systemImage: "person.crop.circle", value: AppTab.profile) {
                ProfileView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // Over every tab: it opens from Activities and from Profile.
        .sheet(isPresented: $model.showsRecords) { RecordsView() }
    }
}

/// On a row whose change is still waiting to be sent (or to be refused): the same mark on every
/// list, so what's waiting shows without opening it.
struct NotSentIcon: View {
    let state: SyncState

    var body: some View {
        if state != .synced {
            Image(systemName: "icloud.and.arrow.up")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Not sent yet")
                .accessibilityIdentifier("row.notSent")
        }
    }
}

/// A strip under the content saying the app is offline, or has changes waiting to be sent.
struct SyncStatusBanner: View {
    @Environment(AppModel.self) private var model
    /// The queued changes, for how many and when the oldest is tried again.
    let pending: [PendingOperation]

    private var pendingCount: Int { pending.count }

    var body: some View {
        if model.isOffline || pendingCount > 0 {
            HStack(spacing: 8) {
                Image(systemName: model.isOffline ? "wifi.slash" : waiting ? "clock.arrow.circlepath" : "arrow.triangle.2.circlepath")
                Text(message)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if model.isSyncing {
                    ProgressView()
                }
            }
            .font(.footnote)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.thinMaterial)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sync.banner")
        }
    }

    /// The oldest change failed and waits before its next try.
    private var waiting: Bool {
        SyncBannerText.nextTry(of: pending).map { $0 > .now } ?? false
    }

    private var message: String {
        SyncBannerText.message(pending: pendingCount, offline: model.isOffline, nextTry: SyncBannerText.nextTry(of: pending))
    }
}
