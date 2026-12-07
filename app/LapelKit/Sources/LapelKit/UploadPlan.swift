import Foundation

/// A picture that's ready to send: a 400×400 JPEG, rotated by 180 degrees.
public struct Frame: Sendable, Equatable {
    public let jpeg: Data
    public let milliseconds: Int

    public init(jpeg: Data, milliseconds: Int = 0) {
        self.jpeg = jpeg
        self.milliseconds = milliseconds
    }
}

/// The messages that upload an image or GIF, in order. The sequence and the
/// delays copy the official app's, and match tools/beam_upload.py.
struct UploadPlan {
    enum Step: Equatable {
        case write(WriteRequest, delay: Int = 0)  // milliseconds before the write
        case startNotifications
        case checkSegmentSize
    }

    static let segmentSize = 4096
    static let chunkSize = 20

    let start: [Step]
    let pictures: [[Step]]
    /// Ends a GIF. Also ends it early, after any complete frame.
    let end: [Step]

    init(frames: [Frame], id: ContentID) throws {
        guard let first = frames.first,
              frames.allSatisfy({ !$0.jpeg.isEmpty && $0.jpeg.count <= Limits.jpegSize })
        else { throw ButtonError.unusablePicture }

        if frames.count == 1 {
            start = [.startNotifications, try Self.control([6])]
            pictures = [
                [try Self.control([1, 1] + UInt32(first.jpeg.count).littleEndianBytes + id.data)]
                    + (try Self.file(first.jpeg)) + [try Self.control([5])]
            ]
            end = []
        } else {
            guard Limits.framesPerClip.contains(frames.count) else {
                throw ButtonError.unusablePicture
            }
            start = [
                // The official app writes the ID twice: once to create the
                // clip, and once to select it.
                .write(try WriteRequest(.clipID, id.data)),
                .write(try WriteRequest(.clipID, id.data)),
                .write(try WriteRequest(.clipFrameCount, Data([UInt8(frames.count)]))),
                .startNotifications,
                try Self.control([6]),
                try Self.control([1, 3] + UInt32(frames.count).littleEndianBytes + id.data),
            ]
            pictures = try frames.enumerated().map { number, frame in
                let duration = UInt16(clamping: max(frame.milliseconds / 10, 1))
                let header = [1, 1] + UInt32(frame.jpeg.count).littleEndianBytes + id.data
                    + [UInt8(number)] + duration.littleEndianBytes
                return [try Self.control(header, delay: number == 0 ? 0 : 250)]
                    + (try Self.file(frame.jpeg)) + [try Self.control([5, 1])]
            }
            end = [try Self.control([5, 3], delay: 250)]
        }
    }

    private static func control(_ bytes: [UInt8], delay: Int = 0) throws -> Step {
        .write(try WriteRequest(.transferControl, Data(bytes)), delay: delay)
    }

    /// The segments of one JPEG, and then the message that verifies it.
    private static func file(_ jpeg: Data) throws -> [Step] {
        let jpeg = Data(jpeg)  // indexes from 0
        var steps: [Step] = [.checkSegmentSize]
        for offset in stride(from: 0, to: jpeg.count, by: segmentSize) {
            let segment = Data(jpeg[offset ..< min(offset + segmentSize, jpeg.count)])
            steps.append(try control([2] + UInt32(offset).littleEndianBytes,
                                     delay: offset == 0 ? 100 : 250))
            var last = 0
            for (number, at) in stride(from: 0, to: segment.count, by: chunkSize).enumerated() {
                let chunk = Data(segment[at ..< min(at + chunkSize, segment.count)])
                let delay = number == 0 ? 100 : (number % 5 == 0 ? 10 : 4)
                steps.append(.write(try WriteRequest(.transferData, chunk), delay: delay))
                last = number
            }
            steps.append(try control([3] + stm32CRC(segment).littleEndianBytes,
                                     delay: last % 5 == 4 ? 10 : 4))
        }
        steps.append(try control([4, 0, 0, 0, 0] + UInt32(jpeg.count).littleEndianBytes
                                 + stm32CRC(jpeg).littleEndianBytes, delay: 250))
        return steps
    }
}
