import AppKit
import RobosledKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store(feed: AppDelegate.feed())
    let loginItem = LoginItem()
    private(set) lazy var updater = Updater(
        fetch: store.feed.fetch, runner: store.feed.runner, defaults: store.feed.defaults,
        installed: { [store] in
            Updater.Installed(robosled: store.binary,
                              app: AppDelegate.version.flatMap { Version($0) })
        })
    /// The bundle's version; nil in a development build.
    static var version: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }
    /// Set by the menu bar label, the one view that lives as long as the app.
    var openTimeline: (() -> Void)?

    private static func feed() -> Feed {
        #if DEBUG
        if let fixture = Present.fixtureFeed(CommandLine.arguments) { return fixture }
        #endif
        return .live
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.start()
        updater.start()
        #if DEBUG
        Present.measureIfAsked(store: store)
        #endif
    }

    /// Quitting while an update runs brew, from the menu while the timeline is open or from the
    /// system, asks first: the popover's Quit waits for it instead.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard updater.busy else { return .terminateNow }
        let alert = AlertText.Alert(title: "An update is running",
                                    message: "Homebrew is still updating. Quitting now can stop it partway; the popover says when it is done.",
                                    confirm: "Quit Anyway")
        return Confirm.ask(alert) ? .terminateNow : .terminateCancel
    }

    /// Opening the app from Finder or Spotlight while it runs: the menu bar extra may be hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showTimeline()
        return false
    }

    func showTimeline() {
        openTimeline?()
        NSApp.activate()
    }

    /// While the timeline is open the app has a Dock icon and a menu, like any app with a window.
    func timelineOpen(_ open: Bool) {
        NSApp.setActivationPolicy(open ? .regular : .accessory)
        if open { NSApp.activate() }
    }
}
