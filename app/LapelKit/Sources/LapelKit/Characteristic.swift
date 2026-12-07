import Foundation

/// The Bluetooth characteristics that the app may use, named as in
/// docs/protocol.md.
///
/// Some are left out on purpose: a0009 (resets pairing), a000d (shuts the
/// radio down), c0009 (reading it disconnects the button), and the serial
/// number characteristics. Code that uses this type can't reach them.
public enum Characteristic: String, CaseIterable, Sendable {
    case activeContent = "a0001"
    case brightness = "a0002"
    case autoAdjust = "a0003"
    case freeSlots = "a0006"
    case configID = "a0007"
    case dimLevel = "a000a"
    case autoDim = "a000b"
    case autoOff = "a000c"

    case imageCount = "b0001"
    case imageIndex = "b0002"
    case imageID = "b0003"
    case deleteImage = "b0004"
    case lookUp = "b0006"

    case slideshowCount = "c0001"
    case slideshowIndex = "c0002"
    case slideshowID = "c0003"
    case deleteSlideshow = "c0004"
    case slideCount = "c0005"
    case slideIndex = "c0006"
    case slideID = "c0007"

    case clipCount = "d0001"
    case clipIndex = "d0002"
    case clipID = "d0003"
    case deleteClip = "d0004"
    case clipFrameCount = "d0005"

    case transferControl = "e0001"
    case transferData = "e0002"
    case segmentSize = "e0003"

    case battery = "2a19"

    public var uuidString: String {
        let code = rawValue
        guard code.count == 5, let service = code.first else { return code.uppercased() }
        let format: (String, String) = switch service {
        case "a": ("7253", "742a-4d46-b9da-685278cf4f1a")
        case "b": ("5e82", "db47-421a-99df-ce241f539bb9")
        case "c": ("38bb", "064f-4251-9929-f00f49b22d1b")
        case "d": ("99ce", "4d11-4477-b0fc-cf126889724c")
        default: ("5cee", "f17a-43c4-b4c6-1771fca1bc8f")
        }
        return "\(format.0)\(code.dropFirst())-\(format.1)".uppercased()
    }
}
