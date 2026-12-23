import AppKit
import RobosledKit
import SwiftUI

/// The popover's line under the header while a newer release is out, or Update has something to
/// say; nothing otherwise.
struct UpdateLine: View {
    let updater: Updater
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if updater.hasNews {
            UpdateNews(updater: updater) { dismiss() }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            Divider()
        }
    }
}

/// "Update available: robosled 1.1.0, menu bar 0.5.0" and Update; then what the update is doing,
/// what it did, and the commands to run by hand. In the popover and in Settings.
private struct UpdateNews: View {
    let updater: Updater
    /// Closes the popover before the alert.
    var beforeAsking: () -> Void = {}

    var body: some View {
        let offers = updater.offers
        VStack(alignment: .leading, spacing: 6) {
            if !offers.isEmpty {
                HStack {
                    Text("Update available: " + UpdateWords.offers(offers)).font(.callout)
                    Spacer(minLength: 8)
                    Button("Update") { Task { await updater.update() } }
                        .controlSize(.small)
                        .disabled(updater.progress != nil)
                }
            }
            if let progress = updater.progress {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(progress).font(.caption).foregroundStyle(.secondary)
                    if updater.canStop {
                        Spacer(minLength: 8)
                        Button("Stop") { beforeAsking(); updater.stop() }.controlSize(.small)
                    }
                }
            }
            ForEach(updater.shown, id: \.component) { said in
                Text(said.text).font(.caption).foregroundStyle(.secondary)
                if let command = said.command { ManualCommand(command: command) }
                if let link = said.link { Link(link.absoluteString, destination: link).font(.caption) }
            }
        }
    }
}

/// A command for Terminal and its Copy button: shown, never run.
private struct ManualCommand: View {
    let command: String

    var body: some View {
        HStack {
            Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(2)
            Spacer(minLength: 8)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            .controlSize(.small)
        }
    }
}

/// Settings: the daily check, Check now, what the last check found, and Update.
struct UpdatesSection: View {
    let updater: Updater

    var body: some View {
        Section {
            Toggle("Check for updates daily", isOn: Binding(get: { updater.enabled }, set: { updater.enabled = $0 }))
            HStack(alignment: .firstTextBaseline) {
                Text(UpdateWords.result(updater.record, offers: updater.offers))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                if updater.checking { ProgressView().controlSize(.small) }
                Button("Check now") { Task { await updater.check() } }.disabled(updater.checking)
            }
            if updater.hasNews { UpdateNews(updater: updater) }
            Text("Asks api.github.com for the latest releases of robosled and this app, with no account.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("Updates")
        }
    }
}

enum UpdateWords {
    /// "robosled 1.1.0, menu bar 0.5.0".
    static func offers(_ offers: [UpdateOffer]) -> String {
        offers.map { "\($0.component.title) \($0.latest)" }.joined(separator: ", ")
    }

    /// The last check's result: its error, what is newer, or that both are up to date.
    static func result(_ record: UpdateRecord, offers: [UpdateOffer]) -> String {
        let when = { (d: Date) in d.formatted(date: .abbreviated, time: .shortened) }
        if let error = record.error, let at = record.attempted {
            return "The check on \(when(at)) failed: \(error)"
        }
        guard let at = record.attempted else { return "Not checked yet." }
        if !offers.isEmpty { return "Newer releases are out. Checked \(when(at))." }
        let latest = Component.allCases.compactMap { c in record.latest[c].map { "\(c.title) \($0)" } }
        return "Up to date\(latest.isEmpty ? "" : " (latest: " + latest.joined(separator: ", ") + ")"). Checked \(when(at))."
    }
}
