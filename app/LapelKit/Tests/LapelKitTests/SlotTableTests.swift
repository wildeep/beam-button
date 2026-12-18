import Foundation
import Testing
@testable import LapelKit

struct SlotTableTests {
    /// Option 14's format: 16 system slots, an orphaned 3-frame clip, one
    /// stored image, and empty slots after that.
    private func dump(lineEnding: String = "\r\n") -> String {
        (0 ..< 128).map { number in
            let (id, valid, type): (String, Int, String) = switch number {
            case ..<2: ("0000000000000000", 1, "CONFIG")
            case ..<16: ("7000000000000000", 1, "FACTORY")
            case ..<19: ("6f0f010000000000", 1, "IMAGE GIFCLIP")
            case 19: ("a469020000000000", 1, "IMAGE")
            default: ("ffffffffffffffff", 0, "NONE")
            }
            return String(format: "Slot %3d Addr=0x%08x uniqueID=%@ Valid = %d Type = %@ ",
                          number, number * 0x80000, id, valid, type)
        }.joined(separator: lineEnding) + lineEnding + "Select an option > "
    }

    @Test func countsSlotsByID() throws {
        let table = try SlotTable(parsing: dump())
        #expect(table.slotsByID == [0x010F6F: 3, 0x269A4: 1])
        #expect(table.emptySlots == 108)
    }

    @Test func keepsTheEmptyCountCurrent() throws {
        var table = try SlotTable(parsing: dump())
        table.record(ContentID(0x7E570001)!, slots: 5)
        #expect(table.emptySlots == 103)
        table.forget(ContentID(0x269A4)!)
        #expect(table.emptySlots == 104)
        table.forget(ContentID(0x269A4)!)
        #expect(table.emptySlots == 104)
    }

    @Test func rejectsAnIncompleteDump() {
        let partial = dump().components(separatedBy: "\r\n").prefix(100).joined(separator: "\r\n")
        #expect(throws: ButtonError.self) { try SlotTable(parsing: partial) }
    }

    @Test func choosesARunOfFrames() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../samples")
        let picture = try Picture(contentsOf: root.appending(path: "count123.gif"))
        let part = picture.frames(1 ..< 3)
        #expect(part.images.count == 2)
        #expect(part.milliseconds == Array(picture.milliseconds[1 ..< 3]))
        #expect(picture.frames(2 ..< 3).isAnimated == false)
    }
}
