import RobosledKit
import SwiftUI

/// Docker, a block of its own beside the memory bar, from `robosled status --docker`: one line,
/// what its VM takes of the Mac; open, the VM's own bar and the running containers.
struct DockerSection: View {
    let model: DockerModel
    /// The main bar's Docker part, whose zones the container rows' swatches show.
    var vmMiB: Int64?
    @Binding var disclosures: Disclosures
    /// Lit for a moment when the main bar's Docker part opens it.
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DisclosureLine(disclosures: $disclosures, block: .docker) {
                Text("Docker").font(.subheadline.weight(.semibold))
                if let line = model.headline {
                    Text(line).font(.callout.weight(model.onMac == nil ? .regular : .semibold)).monospacedDigit()
                        .foregroundStyle(model.onMac == nil ? Color.secondary : Color.primary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                // A configuration mistake, or a backend to switch from, is shown nowhere else: marked on the closed line.
                if !disclosures.docker.isOpen && (!model.warnings.isEmpty || model.recommendation != nil) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("with warnings")
                }
            }
            if disclosures.docker.isOpen { VStack(alignment: .leading, spacing: 4) { content }.transition(.disclosure) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.docker.opacity(highlighted ? 0.15 : 0))
    }

    @ViewBuilder private var content: some View {
        if let r = model.recommendation {
            Label(r, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        if !model.bar.isEmpty {
            let total = Double(max(1, model.bar.reduce(0) { $0 + $1.mib }))
            Sketch { context, size in
                let parts = Palette.bar(model.bar.map { size.width * Double($0.mib) / total }, size)
                for (part, rect) in zip(model.bar, parts) { Self.draw(&context, rect, part.kind) }
            }
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .accessibilityHidden(true)
            FlowLayout {
                ForEach(model.bar, id: \.text) { part in
                    HStack(spacing: 4) {
                        Swatch { Self.draw(&$0, $1, part.kind) }
                        Text(part.text)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            if model.bar.contains(where: { $0.kind == .vm }) {
                Text("The VM itself: memory Linux keeps for its file cache and kernel, not yet given back to the Mac.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        if let free = model.freeInVM { Text(free).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
        if let note = model.note, note != model.headline {
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        let zones = vmMiB.flatMap { model.zones(vmMiB: $0)?.zones } ?? []
        ScrollsPast(count: model.rows.count, rowHeight: 34) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Swatch(zones.firstIndex { $0.name == row.name }.map { .zone(docker: true, index: $0) })
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.name).lineLimit(1).truncationMode(.middle)
                            Text(row.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Text(row.usage).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
        ForEach(model.warnings, id: \.self) { w in
            Label(w, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
        }
    }

    /// The containers in Docker's colour and the VM itself in Other's grey, hatched as every part of a block is.
    private static func draw(_ sketch: inout Sketcher, _ rect: CGRect, _ kind: DockerModel.Part.Kind) {
        switch kind {
        case .containers: Palette.hatch(&sketch, rect, Palette.docker)
        case .vm: Palette.hatch(&sketch, rect, Palette.zoneColors[Palette.otherIndex])
        case .mayTake: sketch.fill(Path(rect), with: Color.primary.opacity(0.07))
        }
    }
}
