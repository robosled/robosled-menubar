import Foundation

/// What the menu bar icon shows for one reading: the running count is the document's holds, the
/// waiting count its live tickets.
package enum IconState: Sendable, Equatable {
    case idle, running(Int), waiting(running: Int, waiting: Int), pressure, unavailable

    package init(_ reading: StatusReading) {
        guard case .document(let doc, _) = reading else {
            self = .unavailable
            return
        }
        let waiting = doc.tickets.count(where: \.live)
        if ["yellow", "red", "floor"].contains(doc.watch.level) {
            self = .pressure
        } else if waiting > 0 {
            self = .waiting(running: doc.holds.count, waiting: waiting)
        } else if !doc.holds.isEmpty {
            self = .running(doc.holds.count)
        } else {
            self = .idle
        }
    }
}
