import CoreGraphics
import Foundation
import Testing
@testable import LapelKit

private let newID = ContentID(0x7E570001)!
private let gifOnDisplay = ContentID(0x269AB)!

private func samples(_ name: String) throws -> Picture {
    let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../samples")
    return try Picture(contentsOf: root.appending(path: name))
}

private func sampleFrames(_ name: String) throws -> [Frame] {
    try samples(name).frames(framing: Framing())
}

struct SessionTests {
    let button = SimulatedButton(speed: 0)
    var session: ButtonSession { ButtonSession(transport: button) }

    @Test func listsEverythingDespiteLowClipCount() async throws {
        let contents = try await session.contents()
        #expect(contents.items.map(\.id.value) == [0x269A4, 0x920F66D6, 0x269A9, 0x269AB, 0x26D11])
        #expect(contents.items.map(\.kind) == [.image, .gif(frames: 3), .gif(frames: 6), .gif(frames: 8), .image])
        #expect(contents.activeID == gifOnDisplay)
        #expect(contents.canAddClip)
    }

    @Test func refusesBeforeSendingWhenOnlyOrphanedSlotsAreFree() async throws {
        await button.configure { $0.usableSlots = 2 }
        let frames = try sampleFrames("count123.gif")
        await #expect(throws: ButtonError.noRoom) {
            try await session.upload(frames, as: newID, unusableSlots: 35, cancellation: .init()) { _ in }
        }
        #expect(await button.stored.isEmpty)
    }

    @Test(arguments: ["usb_test.png", "count123.gif"])
    func uploadsAndShows(name: String) async throws {
        let frames = try sampleFrames(name)
        let before = try await session.contents()
        let progress = Recorder()
        try await session.upload(frames, as: newID, cancellation: .init()) { progress.add($0) }
        let after = try await session.contents()
        #expect(await button.stored == frames.map(\.jpeg))
        #expect(after.items.dropLast() == before.items[...])
        #expect(after.items.last?.kind == (frames.count == 1 ? .image : .gif(frames: frames.count)))
        #expect(after.activeID == newID)
        #expect(after.freeSlots == before.freeSlots - frames.count)
        #expect(progress.values == progress.values.sorted() && progress.values.last == 1)
        if frames.count > 1 {
            #expect(await button.clips[1]?.durations == frames.map(\.milliseconds))
        }
    }

    @Test(arguments: [1, 2, 3])
    func rejectedPictureLeavesNothingBehind(number: Int) async throws {
        let before = try await session.contents()
        await button.configure { $0.rejectPicture = number }
        await #expect(throws: ButtonError.rejected(code: 0x11)) {
            try await session.upload(sampleFrames("count123.gif"), as: newID, cancellation: .init()) { _ in }
        }
        #expect(try await session.contents() == before)
    }

    @Test(arguments: ["usb_test.png", "count123.gif"], [0.0, 0.2, 0.5, 0.9, 1.0])
    func cancelingLeavesNothingBehind(name: String, at point: Double) async throws {
        let before = try await session.contents()
        let cancellation = UploadCancellation()
        await #expect(throws: ButtonError.canceled) {
            try await session.upload(sampleFrames(name), as: newID, cancellation: cancellation) {
                if $0 >= point { cancellation.cancel() }
            }
        }
        #expect(try await session.contents() == before)
    }

    @Test func fullButtonIsLeftAlone() async throws {
        // The button reports 35 free slots here, but none can be used.
        await button.configure { $0.usableSlots = 0 }
        let before = try await session.contents()
        for name in ["usb_test.png", "count123.gif"] {
            await #expect(throws: ButtonError.noRoom) {
                try await session.upload(sampleFrames(name), as: newID, cancellation: .init()) { _ in }
            }
            #expect(try await session.contents() == before)
        }
    }

    @Test func neverReplacesAStoredClip() async throws {
        await button.configure { $0.clipCount = 0 }
        let before = try await session.contents()
        #expect(!before.canAddClip)
        await #expect(throws: ButtonError.clipListUnsafe) {
            try await session.upload(sampleFrames("count123.gif"), as: newID, cancellation: .init()) { _ in }
        }
        #expect(try await session.contents() == before)
        // With entry 0 empty, the same count is safe.
        await button.configure { $0.clips[0] = nil }
        try await session.upload(sampleFrames("count123.gif"), as: newID, cancellation: .init()) { _ in }
        #expect(await button.clips[0]?.id == newID)
    }

    @Test func lostConnectionEndsTheUpload() async throws {
        await button.configure { $0.disconnectAtWrite = 300 }
        await #expect(throws: ButtonError.disconnected) {
            try await session.upload(sampleFrames("usb_test.png"), as: newID, cancellation: .init()) { _ in }
        }
    }

    @Test func deletingTheItemOnDisplaySwitchesFirst() async throws {
        try await session.delete(gifOnDisplay)
        let writes = await button.log
        let deleted = try #require(writes.firstIndex { $0.characteristic == .deleteClip })
        let switched = try #require(writes.firstIndex { $0.characteristic == .activeContent })
        #expect(switched < deleted)
        #expect(writes.filter { $0.characteristic.rawValue.hasSuffix("0004") }.map(\.data) == [gifOnDisplay.data])
        let contents = try await session.contents()
        #expect(contents.items.count == 4 && contents.activeID != gifOnDisplay)
    }

    @Test func refusesUnsafeDeletes() async throws {
        await #expect(throws: ButtonError.notFound) { try await session.delete(newID) }
        await button.configure { $0.slideshows = [(newID, [ContentID(0x269A4)!, ContentID(0x26D11)!])] }
        await #expect(throws: ButtonError.usedInSlideshow) { try await session.delete(ContentID(0x269A4)!) }
        #expect(await !button.log.contains { $0.characteristic.rawValue.hasSuffix("0004") })
        try await session.delete(newID)
        #expect(try await session.contents().items.count == 5)

        await button.configure {
            $0.images = [ContentID(0x269A4)!]
            $0.clips = Array(repeating: nil, count: 22)
            $0.active = ContentID(0x269A4)
        }
        await #expect(throws: ButtonError.onlyItem) { try await session.delete(ContentID(0x269A4)!) }
    }

    @Test func writesOnlyChangedSettings() async throws {
        let old = try await session.settings()
        var new = old
        new.brightness = 40
        new.autoOff = 1200
        #expect(try await session.apply(new, replacing: old) == new)
        #expect(await button.log.map(\.characteristic) == [.brightness, .autoOff])

        new.brightness = 222  // the erase value
        await #expect(throws: WriteRequest.Refused.self) { try await session.apply(new, replacing: old) }
        #expect(await button.log.count == 2)
    }

    @Test func operationsDoNotOverlap() async throws {
        let session = session
        async let first = session.contents()
        async let second = session.contents()
        async let upload: Void = session.upload(sampleFrames("usb_test.png"), as: newID, cancellation: .init()) { _ in }
        let (a, b) = try await (first, second)
        try await upload
        #expect([5, 6].contains(a.items.count) && [5, 6].contains(b.items.count))
        #expect(try await session.contents().items.count == 6)
    }
}

struct PictureTests {
    @Test func groupsFramesEvenly() {
        #expect(Picture.frameGroups(count: 3, limit: 24) == [0 ..< 1, 1 ..< 2, 2 ..< 3])
        let groups = Picture.frameGroups(count: 100, limit: 24)
        #expect(groups.count == 24 && groups.first?.lowerBound == 0 && groups.last?.upperBound == 100)
        #expect(zip(groups, groups.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(groups.allSatisfy { 4 ... 5 ~= $0.count })
    }

    @Test func readsGIFTiming() throws {
        let picture = try samples("count123.gif")
        #expect(picture.images.count == 3 && picture.milliseconds == [1000, 1000, 1000])
        #expect(try !samples("usb_test.png").isAnimated)
    }

    @Test func framingKeepsThePictureCoveringTheDisplay() {
        var framing = Framing()
        framing.x = 5
        framing.y = -5
        #expect(framing.clamped(width: 800, height: 400).x == 0.5)
        #expect(framing.clamped(width: 800, height: 400).y == 0)
        framing.zoom = 9
        #expect(framing.clamped(width: 400, height: 400).zoom == 4)
        #expect(framing.clamped(width: 400, height: 400).y == -1.5)
    }

    /// Red at the top left must end up at the bottom right, because the button
    /// shows pictures upside down.
    @Test func rotatesForTheButton() throws {
        let context = try #require(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 100, y: 200, width: 200, height: 200))
        let image = try #require(context.makeImage())
        #expect(try isRed(Picture.render(image, framing: Framing()), x: 100, y: 100))
        #expect(try !isRed(Picture.render(image, framing: Framing()), x: 300, y: 300))
        #expect(try isRed(Picture.render(image, framing: Framing(), upsideDown: true), x: 300, y: 300))
        #expect(try !isRed(Picture.render(image, framing: Framing(), upsideDown: true), x: 100, y: 100))
    }

    @Test func makesBaselineJPEGs() throws {
        for name in ["usb_test.png", "count123.gif"] {
            for frame in try sampleFrames(name) {
                let bytes = [UInt8](frame.jpeg)
                #expect(bytes.starts(with: [0xFF, 0xD8]) && bytes.count < Limits.jpegSize)
                let start = try #require((0 ..< bytes.count - 9).first { bytes[$0] == 0xFF && bytes[$0 + 1] == 0xC0 })
                // 8 bits, 400 × 400, three components
                #expect(Array(bytes[start + 4 ... start + 9]) == [8, 1, 0x90, 1, 0x90, 3])
            }
        }
    }

    @Test func refusesOtherFiles() {
        #expect(throws: ButtonError.unusablePicture) { try Picture(data: Data("not a picture".utf8)) }
    }

    private func isRed(_ image: CGImage?, x: Int, y: Int) throws -> Bool {
        let image = try #require(image)
        let bytes = try #require(image.dataProvider?.data as Data?)
        let at = y * image.bytesPerRow + x * 4
        return bytes[at] > 200 && bytes[at + 1] < 50
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Double] = []
    func add(_ value: Double) { lock.withLock { recorded.append(value) } }
    var values: [Double] { lock.withLock { recorded } }
}
