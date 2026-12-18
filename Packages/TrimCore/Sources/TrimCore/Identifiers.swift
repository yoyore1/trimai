import Foundation

/// A typed string ID, so a take ID can't be passed where a project ID belongs.
public struct EntityID<Tag>: Hashable, Comparable, Codable, Sendable, CodingKeyRepresentable,
    ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public static func unique() -> EntityID { EntityID(UUID().uuidString.lowercased()) }

    public var description: String { rawValue }
    public static func < (a: EntityID, b: EntityID) -> Bool { a.rawValue < b.rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(rawValue)
    }

    // Lets dictionaries keyed by ID encode as JSON objects with a stable key order.
    public var codingKey: CodingKey { AnyCodingKey(rawValue) }
    public init?<T: CodingKey>(codingKey: T) { rawValue = codingKey.stringValue }
}

struct AnyCodingKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

public enum ProjectTag {}
public enum AssetTag {}
public enum SegmentTag {}
public enum TakeGroupTag {}
public enum WordTag {}
public enum RequirementTag {}
public enum VersionTag {}
public enum RevisionTag {}
public enum ExportTag {}

public typealias ProjectID = EntityID<ProjectTag>
public typealias AssetID = EntityID<AssetTag>
public typealias SegmentID = EntityID<SegmentTag>
public typealias TakeGroupID = EntityID<TakeGroupTag>
public typealias WordID = EntityID<WordTag>
public typealias RequirementID = EntityID<RequirementTag>
public typealias VersionID = EntityID<VersionTag>
/// Written as "v1-r4": version one, revision four.
public typealias RevisionID = EntityID<RevisionTag>
public typealias ExportID = EntityID<ExportTag>
