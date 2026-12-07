import Foundation
import ImageIO

/// A stand-in for a real button, for tests and for running the app without
/// hardware. It follows the behavior recorded in docs/protocol.md, including
/// the clip count that's too low after deletes.
public actor SimulatedButton: ButtonTransport {
    struct Clip { var id: ContentID; var declared: Int; var durations: [Int] = [] }
    struct Transfer { var id: ContentID; var size: Int; var received = Data(); var duration = 0 }

    var images: [ContentID]
    var clips: [Clip?] = Array(repeating: nil, count: Limits.clips)
    var clipCount: Int
    var slideshows: [(id: ContentID, slides: [ContentID])] = []
    var active: ContentID?
    var settings = ButtonSettings()
    var usableSlots: Int
    var orphanedSlots: Int
    private(set) var log: [WriteRequest] = []
    private(set) var stored: [Data] = []

    private var imageIndex = 0, clipIndex = 0, slideshowIndex = 0, slideIndex = 0
    private var lookUpResult = Data(repeating: 0, count: 8)
    private var transfer: Transfer?
    private var gifID: ContentID?
    private var segment: Data?
    private var replies: [Data] = []
    private var notifies = false
    private var isConnected = true
    private let speed: Double

    /// For tests: reject the picture with this number, or drop the connection
    /// at this write.
    var rejectPicture: Int?
    var disconnectAtWrite: Int?
    private var pictureCount = 0

    private let end = AsyncStream.makeStream(of: Never.self)
    public nonisolated var connectionEnd: AsyncStream<Never> { end.stream }

    /// `speed` scales the delays: 1 is close to a real button, 0 has none.
    public init(speed: Double = 1) {
        func id(_ value: UInt64) -> ContentID { ContentID(value)! }
        self.speed = speed
        let gifs = [(0, id(0x920F_66D6), 3), (3, id(0x269A9), 6), (4, id(0x269AB), 8)]
        images = [id(0x269A4)] + gifs.flatMap { Array(repeating: $0.1, count: $0.2) } + [id(0x26D11)]
        for (entry, id, count) in gifs {
            clips[entry] = Clip(id: id, declared: count, durations: Array(repeating: 100, count: count))
        }
        clipCount = 2
        active = id(0x269AB)
        orphanedSlots = 35
        usableSlots = Limits.slots - 35 - images.count
    }

    func configure(_ change: @Sendable (isolated SimulatedButton) -> Void) { change(self) }

    public func pause(milliseconds: Int) async {
        guard speed > 0 else { return }
        try? await Task.sleep(for: .milliseconds(Double(milliseconds) * speed))
    }

    public func disconnect() {
        isConnected = false
        transfer = nil
        end.continuation.finish()
    }

    public func startTransferReplies() throws {
        guard isConnected else { throw ButtonError.disconnected }
        notifies = true
    }

    public func transferReplies(waitingUpTo milliseconds: Int) -> [Data] {
        defer { replies = [] }
        return replies
    }

    public func read(_ characteristic: Characteristic) async throws -> Data {
        guard isConnected else { throw ButtonError.disconnected }
        await pause(milliseconds: 30)
        let empty = Data(repeating: 0xFF, count: 8)
        let show = slideshows.indices.contains(slideshowIndex) ? slideshows[slideshowIndex] : nil
        switch characteristic {
        case .activeContent: return active?.data ?? Data(count: 8)
        case .brightness: return Data([UInt8(settings.brightness)])
        case .autoAdjust: return Data([settings.autoAdjust ? 1 : 0])
        case .dimLevel: return Data([UInt8(settings.dimLevel)])
        case .autoDim: return Data(littleEndian: UInt16(settings.autoDim))
        case .autoOff: return Data(littleEndian: UInt16(settings.autoOff))
        case .freeSlots: return Data([UInt8(usableSlots + orphanedSlots)])
        case .imageCount: return Data([UInt8(images.count)])
        case .imageID: return images.indices.contains(imageIndex) ? images[imageIndex].data : empty
        case .lookUp: return lookUpResult
        case .clipCount: return Data([UInt8(bitPattern: Int8(clipCount))])
        case .clipID: return clips[clipIndex]?.id.data ?? empty
        case .clipFrameCount: return Data([UInt8(clips[clipIndex]?.declared ?? 0)])
        case .slideshowCount: return Data([UInt8(slideshows.count)])
        case .slideshowID: return show?.id.data ?? empty
        case .slideCount: return Data([UInt8(show?.slides.count ?? 0)])
        case .slideID:
            guard let show, show.slides.indices.contains(slideIndex) else { return empty }
            return show.slides[slideIndex].data
        case .segmentSize: return Data(littleEndian: UInt32(4096))
        case .battery: return Data([87])
        case .configID, .imageIndex, .deleteImage, .slideshowIndex, .deleteSlideshow, .slideIndex,
             .clipIndex, .deleteClip, .transferControl, .transferData:
            throw ButtonError.unsupportedButton
        }
    }

    public func write(_ request: WriteRequest) async throws {
        guard isConnected else { throw ButtonError.disconnected }
        log.append(request)
        if log.count == disconnectAtWrite {
            disconnect()
            throw ButtonError.disconnected
        }
        let data = request.data
        switch request.characteristic {
        case .activeContent:
            let id = ContentID(data)
            active = slideshows.first { $0.id == id }?.slides.first ?? id
        case .brightness: settings.brightness = Int(data[0])
        case .autoAdjust: settings.autoAdjust = data[0] == 1
        case .dimLevel: settings.dimLevel = Int(data[0])
        case .autoDim: settings.autoDim = Int(data.littleEndian(UInt16.self))
        case .autoOff: settings.autoOff = Int(data.littleEndian(UInt16.self))
        case .imageIndex: imageIndex = Int(data[0])
        case .slideshowIndex: slideshowIndex = Int(data[0])
        case .slideIndex: slideIndex = Int(data[0])
        case .clipIndex: clipIndex = Int(data[0])
        case .lookUp:
            let id = ContentID(data)!
            let type: UInt8 = !images.contains(id) ? 0xFF : clips.contains { $0?.id == id } ? 0x18 : 8
            lookUpResult = Data([type] + [UInt8](repeating: 0, count: 7))
        case .clipID: createOrSelectClip(ContentID(data)!)
        case .clipFrameCount: clips[clipIndex]?.declared = Int(data[0])
        case .deleteImage, .deleteClip: delete(ContentID(data)!)
        case .deleteSlideshow: slideshows.removeAll { $0.id == ContentID(data) }
        case .transferData: segment?.append(data)
        case .transferControl: await control([UInt8](data))
        default: break
        }
    }

    private func createOrSelectClip(_ id: ContentID) {
        if let index = clips.firstIndex(where: { $0?.id == id }) {
            clipIndex = index
        } else if clipCount <= 0 {
            clips[0] = Clip(id: id, declared: 0)  // Replaces whatever is there.
            clipCount = 1
        } else if let index = clips.firstIndex(where: { $0 == nil }) {
            clips[index] = Clip(id: id, declared: 0)
            clipCount += 1
        }
    }

    private func delete(_ id: ContentID) {
        usableSlots += images.filter { $0 == id }.count
        images.removeAll { $0 == id }
        if let index = clips.firstIndex(where: { $0?.id == id }) {
            clips[index] = nil
            clipCount -= 1
        }
        if active == id { active = images.first }
    }

    private func reply(_ code: UInt8) { if notifies { replies.append(Data([code])) } }

    private func control(_ bytes: [UInt8]) async {
        let data = Data(bytes)
        func number(_ at: Int) -> Int { Int(Data(data[at...]).littleEndian(UInt32.self)) }
        switch bytes[0] {
        case 6:
            transfer = nil
            gifID = nil
            reply(0)
        case 1 where bytes[1] == 3:
            gifID = ContentID(Data(data[6 ..< 14]))
            reply(0)
        case 1:
            await pause(milliseconds: 2500)  // erasing a slot
            guard usableSlots > 0 else { return reply(7) }
            transfer = Transfer(id: ContentID(Data(data[6 ..< 14]))!, size: number(2))
            if bytes.count == 17 { transfer?.duration = Int(Data(data[15...]).littleEndian(UInt16.self)) * 10 }
            reply(0)
        case 2:
            segment = transfer?.received.count == number(1) ? Data() : nil
            reply(segment == nil ? 0x0D : 0)
        case 3:
            guard let segment, Int(stm32CRC(segment)) == number(1) else { return reply(9) }
            transfer?.received.append(segment)
            self.segment = nil
            reply(0)
        case 4:
            let file = transfer?.received ?? Data()
            reply(file.count == number(5) && Int(stm32CRC(file)) == number(9) ? 0 : 0x10)
        case 5 where bytes.count == 2 && bytes[1] == 3:
            gifID = nil
            reply(0)
        default:
            guard let finished = transfer else { return reply(0) }
            transfer = nil
            pictureCount += 1
            guard pictureCount != rejectPicture, isUsable(finished) else { return reply(0x11) }
            stored.append(finished.received)
            images.append(finished.id)
            usableSlots -= 1
            active = finished.id
            if gifID != nil, let index = clips.firstIndex(where: { $0?.id == finished.id }) {
                clips[index]?.durations.append(finished.duration)
            }
        }
    }

    private func isUsable(_ file: Transfer) -> Bool {
        guard file.received.count == file.size,
              let source = CGImageSourceCreateWithData(file.received as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
        return image.width == Limits.pixels && image.height == Limits.pixels
    }
}
