import Foundation

/// The button's storage slots, as factory menu option 14 lists them over USB.
///
/// The free slot count that the button reports over Bluetooth includes
/// orphaned slots: old data that the button dropped from its lists without
/// erasing. Uploads can't use them. This table tells them apart.
public struct SlotTable: Sendable, Equatable, Codable {
    /// User slots that hold data, by the content ID in their headers.
    public private(set) var slotsByID: [UInt64: Int]
    /// User slots that were never used or were erased, which uploads can use.
    /// Kept current as Lapel adds and deletes items.
    public private(set) var emptySlots: Int

    /// Slots 0 to 15 hold settings and built-in pictures.
    static let userSlots = 16 ..< 128

    public init(slotsByID: [UInt64: Int], emptySlots: Int) {
        self.slotsByID = slotsByID
        self.emptySlots = emptySlots
    }

    /// Reads option 14's output, such as
    /// `Slot  16 Addr=0x00800000 uniqueID=6f0f010000000000 Valid = 1 Type = IMAGE GIFCLIP`.
    public init(parsing text: String) throws {
        let line = /Slot\s+(\d+)\s+Addr=0x[0-9a-fA-F]+\s+uniqueID=([0-9a-fA-F]{16})\s+Valid = (\d)/
        var seen = Set<Int>()
        var slotsByID: [UInt64: Int] = [:]
        var empty = 0
        for match in text.matches(of: line) {
            guard let number = Int(match.1), Self.userSlots.contains(number) || number < 16 else { continue }
            seen.insert(number)
            guard Self.userSlots.contains(number) else { continue }
            let hex = Array(match.2)
            let bytes = stride(from: 0, to: 16, by: 2).compactMap { UInt8(String(hex[$0 ... $0 + 1]), radix: 16) }
            if match.3 == "0" {
                empty += 1
            } else if let id = ContentID(Data(bytes)) {
                slotsByID[id.value, default: 0] += 1
            }
        }
        guard seen.count == 128 else { throw ButtonError.unsupportedButton }
        self.init(slotsByID: slotsByID, emptySlots: empty)
    }

    /// Records that an item's slots were erased, as deleting does.
    public mutating func forget(_ id: ContentID) {
        emptySlots += slotsByID.removeValue(forKey: id.value) ?? 0
    }

    /// Records an item that was added, one slot for each frame.
    public mutating func record(_ id: ContentID, slots: Int) {
        slotsByID[id.value, default: 0] += slots
        emptySlots = max(0, emptySlots - slots)
    }
}
