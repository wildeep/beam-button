import Foundation
import Testing
@testable import LapelKit

struct PacketTests {
    struct Plan: Decodable {
        struct Picture: Decodable { let hex: String; let ms: Int }
        let id: UInt64
        let frames: [Picture]
        let steps: [String]
    }

    static func plans() throws -> [String: Plan] {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/plans", withExtension: "json"))
        return try JSONDecoder().decode([String: Plan].self, from: Data(contentsOf: url))
    }

    @Test(arguments: ["image", "wholeSegments", "gif"])
    func matchesPythonTool(name: String) throws {
        let expected = try #require(try Self.plans()[name])
        let frames = expected.frames.map { Frame(jpeg: Data(hex: $0.hex), milliseconds: $0.ms) }
        let plan = try UploadPlan(frames: frames, id: #require(ContentID(expected.id)))
        let steps = (plan.start + plan.pictures.flatMap { $0 } + plan.end).map { step in
            switch step {
            case .startNotifications: "notify e0001 0"
            case .checkSegmentSize: "read e0003 0"
            case .write(let request, let delay):
                "write \(request.characteristic.rawValue) \(delay) \(request.data.hex)"
            }
        }
        // The session itself writes a0007 and a0001, the last two steps.
        #expect(steps == expected.steps.dropLast(2))
        #expect(expected.steps.last == "write a0001 0 \(ContentID(expected.id)!.data.hex)")
    }

    /// Every one-byte and two-byte value, for every characteristic.
    @Test func onlySafeValuesAreAllowed() {
        for characteristic in Characteristic.allCases {
            let bytes = (0 ... 255).filter { allowed(characteristic, Data([UInt8($0)])) }
            let expected: [Int] = switch characteristic {
            case .brightness, .dimLevel: Array(0 ... 100)
            case .autoAdjust: [0, 1]
            case .imageIndex, .slideIndex: Array(0 ..< 112)
            case .slideshowIndex: Array(0 ..< 56)
            case .clipIndex: Array(0 ..< 22)
            case .clipFrameCount: Array(2 ... 24)
            case .transferControl: [5, 6]
            case .transferData: Array(0 ... 255)
            default: []
            }
            #expect(bytes == expected, "\(characteristic)")

            let words = (0 ... 65535).filter { allowed(characteristic, Data(littleEndian: UInt16($0))) }
            switch characteristic {
            case .autoDim, .autoOff: #expect(words == [0, 300, 1200, 3600, 7200])
            case .transferControl: #expect(words == [0x0105, 0x0305])
            case .transferData: #expect(words.count == 65536)
            default: #expect(words.isEmpty, "\(characteristic)")
            }
            #expect(!allowed(characteristic, Data()))
        }
    }

    @Test func deletesNeedAStoredItem() throws {
        let id = try #require(ContentID(0x7E570001))
        for characteristic in [Characteristic.deleteImage, .deleteClip, .deleteSlideshow] {
            #expect(!allowed(characteristic, id.data))
        }
        #expect(WriteRequest.deletion(of: .init(id: id, kind: .image)).characteristic == .deleteImage)
        #expect(WriteRequest.deletion(of: .init(id: id, kind: .gif(frames: 2))).characteristic == .deleteClip)
        #expect(WriteRequest.deletion(of: .init(id: id, kind: .slideshow(slides: []))).characteristic
                == .deleteSlideshow)
    }

    @Test func dangerousCharacteristicsDoNotExist() {
        for code in ["a0009", "a000d", "a000e", "c0009", "2a25", "2a27"] {
            #expect(Characteristic(rawValue: code) == nil)
        }
        #expect(Characteristic.activeContent.uuidString == "72530001-742A-4D46-B9DA-685278CF4F1A")
        #expect(Characteristic.lookUp.uuidString == "5E820006-DB47-421A-99DF-CE241F539BB9")
        #expect(Characteristic.slideshowID.uuidString == "38BB0003-064F-4251-9929-F00F49B22D1B")
        #expect(Characteristic.clipCount.uuidString == "99CE0001-4D11-4477-B0FC-CF126889724C")
        #expect(Characteristic.segmentSize.uuidString == "5CEE0003-F17A-43C4-B4C6-1771FCA1BC8F")
        #expect(Characteristic.battery.uuidString == "2A19")
    }

    @Test func contentIDs() {
        #expect(ContentID(0) == nil)
        #expect(ContentID(Data(repeating: 0xFF, count: 8)) == nil)
        #expect(ContentID(0x269AB)?.data.hex == "ab69020000000000")
        #expect(ContentID(Data(hex: "ab69020000000000"))?.value == 0x269AB)
    }

    private func allowed(_ characteristic: Characteristic, _ data: Data) -> Bool {
        (try? WriteRequest(characteristic, data)) != nil
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }

    init(hex: String) {
        let digits = Array(hex)
        self.init(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0 ... $0 + 1]), radix: 16)! })
    }

    @Test func typedPercentagesStayInRange() {
        #expect(ButtonSettings.percentage(from: "30") == 30)
        #expect(ButtonSettings.percentage(from: " 70 % ") == 70)
        #expect(ButtonSettings.percentage(from: "222") == 100)
        #expect(ButtonSettings.percentage(from: "-5") == 0)
        #expect(ButtonSettings.percentage(from: "") == nil)
        #expect(ButtonSettings.percentage(from: "3%0") == nil)
    }
}
