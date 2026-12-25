import Foundation

/// The ranges every integer read from the state directory, and every integer of `status` that
/// feeds arithmetic, is clamped into as it is decoded: no sum or difference the kit takes of them
/// can overflow. Seconds given as numbers are clamped by `seconds`.
enum Clamp {
    /// Sizes in MiB or KiB, counts and whole seconds.
    static let amount: ClosedRange<Int64> = 0...(1 << 40)
    /// A room or a headroom, which can be below 0, and an exit status.
    static let signed: ClosedRange<Int64> = -(1 << 40)...(1 << 40)
    /// Nanoseconds since the epoch, to the year 2116.
    static let time: ClosedRange<Int64> = 0...(1 << 62)

    /// Seconds in `0...(1 << 40)`, finite; a NaN is 0.
    static func seconds(_ s: Double) -> Double { s.isNaN ? 0 : min(max(s, 0), Double(amount.upperBound)) }
}

extension KeyedDecodingContainer {
    func decode(_ key: Key, in range: ClosedRange<Int64>) throws -> Int64 {
        min(max(try decode(Int64.self, forKey: key), range.lowerBound), range.upperBound)
    }

    func decodeIfPresent(_ key: Key, in range: ClosedRange<Int64>) throws -> Int64? {
        try decodeIfPresent(Int64.self, forKey: key).map { min(max($0, range.lowerBound), range.upperBound) }
    }

    func decodeSeconds(_ key: Key) throws -> Double { Clamp.seconds(try decode(Double.self, forKey: key)) }
}

/// A value, or nil where it is not one: an array of these outlives an odd entry.
struct Readable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: any Decoder) throws { value = try? T(from: decoder) }
}

/// Thrown for a document or line of a schema other than 1: its keys may mean something else.
struct OtherSchema: Error {
    let schema: Int64
}

extension KeyedDecodingContainer {
    func checkSchema(_ key: Key) throws {
        let schema = try decode(Int64.self, forKey: key)
        guard schema == 1 else { throw OtherSchema(schema: schema) }
    }
}

extension KeyedDecodingContainer {
    /// A boolean that is false when absent, as every mark and flag added since 0.8.0 is.
    func flag(_ key: Key) throws -> Bool { try decodeIfPresent(Bool.self, forKey: key) ?? false }
}
