import Foundation

/// A write that's safe to send to the button.
///
/// Transports accept only this type, and its initializers check every
/// characteristic and value. This matters because some ordinary-looking writes
/// are destructive: a brightness of 222 erases the button.
public struct WriteRequest: Sendable, Equatable {
    public let characteristic: Characteristic
    public let data: Data

    public struct Refused: Error, Equatable {
        public let characteristic: Characteristic
        public let data: Data
    }

    public init(_ characteristic: Characteristic, _ data: Data) throws {
        guard Self.isAllowed(characteristic, data) else {
            throw Refused(characteristic: characteristic, data: data)
        }
        self.characteristic = characteristic
        self.data = data
    }

    /// The only way to make a delete request. It needs the stored item, so the
    /// ID and the type always match.
    static func deletion(of item: StoredItem) -> WriteRequest {
        let characteristic: Characteristic = switch item.kind {
        case .image: .deleteImage
        case .gif: .deleteClip
        case .slideshow: .deleteSlideshow
        }
        return WriteRequest(unchecked: characteristic, item.id.data)
    }

    private init(unchecked characteristic: Characteristic, _ data: Data) {
        self.characteristic = characteristic
        self.data = data
    }

    private static func isAllowed(_ characteristic: Characteristic, _ data: Data) -> Bool {
        func isByte(in range: ClosedRange<Int>) -> Bool {
            data.count == 1 && range.contains(Int(data.first!))
        }

        switch characteristic {
        case .brightness, .dimLevel:
            return isByte(in: 0 ... 100)
        case .autoAdjust:
            return isByte(in: 0 ... 1)
        case .autoDim, .autoOff:
            return data.count == 2
                && ButtonSettings.delays.contains(Int(data.littleEndian(UInt16.self)))
        case .configID:
            return data.count == 4
        case .activeContent, .lookUp, .clipID:
            return ContentID(data) != nil
        case .imageIndex, .slideIndex:
            return isByte(in: 0 ... Limits.slots - 1)
        case .slideshowIndex:
            return isByte(in: 0 ... Limits.slideshows - 1)
        case .clipIndex:
            return isByte(in: 0 ... Limits.clips - 1)
        case .clipFrameCount:
            return isByte(in: Limits.framesPerClip)
        case .transferControl:
            return isTransferMessage([UInt8](data))
        case .transferData:
            return 1 ... 20 ~= data.count
        case .deleteImage, .deleteClip, .deleteSlideshow:
            return false  // Use deletion(of:).
        case .freeSlots, .imageCount, .imageID, .slideshowCount, .slideshowID, .slideCount,
             .slideID, .clipCount, .segmentSize, .battery:
            return false
        }
    }

    private static func isTransferMessage(_ bytes: [UInt8]) -> Bool {
        switch (bytes.first, bytes.count) {
        case (1, 14): bytes[1] == 1 || bytes[1] == 3  // image or GIF
        case (1, 17): bytes[1] == 1                   // GIF frame
        case (2, 5), (3, 5), (4, 13), (5, 1), (6, 1): true
        case (5, 2): bytes[1] == 1 || bytes[1] == 3   // end of frame or GIF
        default: false
        }
    }
}
