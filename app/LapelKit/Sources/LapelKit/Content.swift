import Foundation

/// The 8-byte ID of an image, GIF, or slideshow on the button.
public struct ContentID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let value: UInt64

    /// Fails for 0 and for all ones, which mean "none" and "empty".
    public init?(_ value: UInt64) {
        guard value != 0, value != .max else { return nil }
        self.value = value
    }

    public init?(_ data: Data) {
        guard data.count == 8 else { return nil }
        self.init(data.littleEndian(UInt64.self))
    }

    public var data: Data { Data(littleEndian: value) }
    public var description: String { "0x" + String(value, radix: 16) }

    /// A random ID, far above the ones that the official app used.
    public static func random(avoiding used: Set<ContentID> = []) -> ContentID {
        while true {
            let value = UInt64(UInt32.random(in: 0x8000_0000 ... 0xFFFF_FFFE))
            if let id = ContentID(value), !used.contains(id) { return id }
        }
    }
}

public struct StoredItem: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case image
        case gif(frames: Int)
        case slideshow(slides: [ContentID])
    }

    public let id: ContentID
    public let kind: Kind

    public init(id: ContentID, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

public struct ButtonContents: Sendable, Equatable {
    public var items: [StoredItem] = []
    public var activeID: ContentID?
    public var freeSlots = 0
    /// Whether a new GIF can be created without replacing a stored one.
    public var canAddClip = true

    public init() {}

    public func slideshows(using id: ContentID) -> [StoredItem] {
        items.filter {
            if case .slideshow(let slides) = $0.kind { slides.contains(id) } else { false }
        }
    }
}

public struct ButtonSettings: Sendable, Equatable {
    /// The only times that the button accepts for dimming and turning off.
    public static let delays = [0, 300, 1200, 3600, 7200]

    public var brightness = 70
    public var autoAdjust = false
    public var dimLevel = 50
    /// Seconds. 0 means never.
    public var autoDim = 0
    public var autoOff = 0

    public init() {}
}

extension ButtonSettings {
    /// Reads a typed percentage, such as "70" or "70%", limited to 0 to 100.
    public static func percentage(from text: String) -> Int? {
        var text = text.trimmingCharacters(in: .whitespaces)
        if text.hasSuffix("%") { text = text.dropLast().trimmingCharacters(in: .whitespaces) }
        return Int(text).map { min(max($0, 0), 100) }
    }
}

public enum Limits {
    public static let slots = 112
    public static let clips = 22
    public static let framesPerClip = 2 ... 24
    public static let slideshows = 56
    public static let jpegSize = 200_000
    public static let pixels = 400
}

extension FixedWidthInteger {
    var littleEndianBytes: [UInt8] { withUnsafeBytes(of: littleEndian) { Array($0) } }
}

extension Data {
    init(littleEndian value: some FixedWidthInteger) { self.init(value.littleEndianBytes) }

    func littleEndian<T: FixedWidthInteger>(_: T.Type) -> T {
        prefix(T.bitWidth / 8).reversed().reduce(0) { $0 << 8 | T(truncatingIfNeeded: $1) }
    }
}
