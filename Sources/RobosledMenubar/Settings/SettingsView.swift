import AppKit
import RobosledKit
import SwiftUI
import UniformTypeIdentifiers

/// The memory kept free for the person, this app's version and its update checks, the robosled in
/// use and another to choose, a state directory for development, the other machines to watch, and
/// launch at login as the system has it.
struct SettingsView: View {
    let store: Store
    let loginItem: LoginItem
    var updater: Updater? = nil

    var body: some View {
        Form {
            ReserveSection(store: store)
            AppSection()
            if let updater { UpdatesSection(updater: updater) }
            BinarySection(store: store)
            StateDirSection(store: store)
            MachinesSettings(store: store)
            Section { LoginItemRow(item: loginItem) }
        }
        .formStyle(.grouped)
        // The window opens at the ideal size, which fits the smallest Mac screens (1280 × 800 and
        // up), resizes between the minimum and maximum, and the form scrolls inside it.
        .frame(minWidth: 420, idealWidth: 480, maxWidth: 720, minHeight: 320, idealHeight: 600, maxHeight: .infinity)
        .onAppear(perform: loginItem.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
    }
}

/// This app's version; Updates, below it, checks for a newer one.
private struct AppSection: View {
    var body: some View {
        Section("robosled-menubar") {
            LabeledContent("Version", value: AppDelegate.version.map { $0 == "0.0.0" ? "local build" : $0 } ?? "development build")
        }
    }
}

private struct BinarySection: View {
    let store: Store
    @State private var choosing = false

    var body: some View {
        Section("robosled") {
            LabeledContent("In use") {
                Text(store.binary.map { SafeText.display($0.url.path) } ?? "None")
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
            }
            if let binary = store.binary {
                LabeledContent("Version", value: binary.version.description)
            }
            LabeledContent("Oldest supported", value: Version.minimum.description)
            if store.binary == nil {
                Text(store.chosenBinary == nil
                    ? "None was found in ~/.local/bin, /opt/homebrew/bin, /usr/local/bin or the app's PATH."
                    : "The chosen file did not answer as robosled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                if store.chosenBinary != nil {
                    Button("Use the one found") { store.choose(binary: nil) }
                }
                Spacer()
                Button("Choose another…") { choosing = true }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { store.choose(binary: url) }
            }
            .fileDialogDefaultDirectory(store.binary?.url.deletingLastPathComponent())
            .fileDialogBrowserOptions(.includeHiddenFiles)
        }
    }
}

private struct StateDirSection: View {
    let store: Store
    @State private var choosing = false

    var body: some View {
        Section {
            LabeledContent("Reading") {
                Text(store.document.map { SafeText.display($0.stateDir) } ?? "Not read yet")
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
            }
            Text(store.chosenStateDir == nil
                ? "The one robosled uses. For development, another directory is a budget of its own."
                : "Chosen, and passed to robosled as ROBOSLED_STATE_DIR.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                if store.chosenStateDir != nil {
                    Button("Use robosled's own") { store.choose(stateDir: nil) }
                }
                Spacer()
                Button("Choose another…") { choosing = true }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { store.choose(stateDir: url) }
            }
            .fileDialogBrowserOptions(.includeHiddenFiles)
        } header: {
            Text("State directory")
        }
    }
}

/// The `ssh` hosts shown under Machines, each with its reserve, as typed: the app refuses none, and `ssh` reads each.
private struct MachinesSettings: View {
    let store: Store
    @State private var adding = ""

    var body: some View {
        Section {
            ForEach(store.hostNames, id: \.self) { host in
                HStack {
                    Text(SafeText.display(host)).textSelection(.enabled)
                    if let threads = store.document(on: host)?.threads { Text(threads).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Remove") { store.hostNames.removeAll { $0 == host } }
                }
                HostReserve(store: store, host: host)
            }
            HStack {
                TextField("Host", text: $adding, prompt: Text("an ssh host, such as build-host")).onSubmit(add)
                Button("Add", action: add).disabled(adding.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Each is read with ssh -o BatchMode=yes: log in once with ssh in Terminal so it needs no password.")
                .font(.caption).foregroundStyle(.secondary)
            if !store.hostNames.isEmpty {
                Text("Keep free: robosled there leaves this share of the machine's memory alone and starts its commands only in the rest. It counts the memory of the system robosled runs in (in WSL2 Linux's, not Windows'), holds back only what your user there starts through robosled, and stops no running job.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Machines")
        }
    }

    private func add() {
        let host = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !store.hostNames.contains(host) else { return }
        store.hostNames.append(host)
        adding = ""
    }
}

/// The toggle shows the service's own status; it is not offered outside /Applications.
private struct LoginItemRow: View {
    let item: LoginItem

    var body: some View {
        if item.state == .notOffered {
            LabeledContent("Launch at login") {
                Text("Offered when robosled runs from /Applications")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        } else {
            Toggle("Launch at login", isOn: Binding(
                get: { item.state == .enabled || item.state == .requiresApproval },
                set: { item.set($0) }))
            Text(words)
                .font(.caption)
                .foregroundStyle(.secondary)
            if item.state == .requiresApproval {
                Button("Open Login Items…", action: item.openSystemSettings)
            }
            if let failure = item.failure {
                Text(failure).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var words: String {
        switch item.state {
        case .enabled: "On: robosled opens when you log in."
        case .requiresApproval: "Waiting for your approval in System Settings, under Login Items."
        case .notRegistered: "Off."
        case .notFound, .notOffered: "The system cannot find this copy of robosled to open at login."
        }
    }
}
