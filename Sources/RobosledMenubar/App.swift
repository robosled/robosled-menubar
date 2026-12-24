import RobosledKit
import SwiftUI

@main
enum Main {
    static func main() {
        #if DEBUG
        if Present.runIfAsked(CommandLine.arguments) { return }
        #endif
        RobosledApp.main()
    }
}

struct RobosledApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: delegate.store, openTimeline: delegate.showTimeline, updater: delegate.updater)
                .background(WindowVisibility { delegate.store.setVisible(.popover, $0) })
        } label: {
            MenuBarLabel(store: delegate.store, delegate: delegate)
        }
        .menuBarExtraStyle(.window)

        Window("Timeline", id: "timeline") {
            TimelineView(store: delegate.store)
                .background(WindowVisibility { delegate.store.setVisible(.timeline, $0) })
                .onAppear { delegate.timelineOpen(true) }
                .onDisappear { delegate.timelineOpen(false) }
        }
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView(store: delegate.store, loginItem: delegate.loginItem, updater: delegate.updater)
                .background(WindowVisibility { delegate.store.setVisible(.settings, $0) })
        }
    }
}

private struct MenuBarLabel: View {
    let store: Store
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: MenuBarIcon.image(for: store.icon))
            .accessibilityLabel(MenuBarIcon.words(store.icon))
            .onAppear { delegate.openTimeline = { openWindow(id: "timeline") } }
    }
}
