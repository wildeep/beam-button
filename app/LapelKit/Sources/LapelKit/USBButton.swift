import Darwin
import Foundation
import IOKit
import IOKit.serial

/// The button's USB serial port, which runs the factory test menu.
///
/// Lapel sends this port one thing only: option 14 (Dump slot Header), which
/// prints the slot table and changes nothing. Never send it data that starts
/// with byte 07: the firmware reads that as a desktop-app packet, and some of
/// those delete content.
public enum USBButton {
    /// STMicroelectronics' stock Virtual COM Port, as the button reports it.
    static let vendorID = 0x0483
    static let productID = 0x5740
    /// `_IO('t', 13)`: no other process can open the port while Lapel has it.
    private static let exclusive: UInt = 0x2000_740D

    /// The button's serial device, such as `/dev/cu.usbmodem1234`, if it's
    /// connected with a data cable.
    public static func path() -> String? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard number(service, "idVendor") == vendorID, number(service, "idProduct") == productID,
                  let path = IORegistryEntryCreateCFProperty(service, kIOCalloutDeviceKey as CFString,
                                                             kCFAllocatorDefault, 0)?
                      .takeRetainedValue() as? String
            else { continue }
            return path
        }
        return nil
    }

    private static func number(_ service: io_object_t, _ key: String) -> Int? {
        IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                        IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            as? Int
    }

    /// Asks the factory menu for the slot table. Takes a few seconds.
    public static func slotTable(at path: String) async throws -> SlotTable {
        let text = try await Task.detached { try dumpSlots(at: path) }.value
        return try SlotTable(parsing: text)
    }

    private static func dumpSlots(at path: String) throws -> String {
        let port = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard port >= 0 else { throw ButtonError.notResponding }
        defer { close(port) }
        guard ioctl(port, exclusive) == 0 else { throw ButtonError.notResponding }
        var options = termios()
        tcgetattr(port, &options)
        cfmakeraw(&options)
        tcsetattr(port, TCSANOW, &options)
        tcflush(port, TCIOFLUSH)

        // The menu reads whole lines, so the line ending is what runs the option.
        let command = Array("14\r\n".utf8)
        guard write(port, command, command.count) == command.count else { throw ButtonError.notResponding }

        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = Date.now.addingTimeInterval(15)
        var lastSlotSeen: Date?
        while Date.now < deadline {
            var request = pollfd(fd: port, events: Int16(POLLIN), revents: 0)
            if poll(&request, 1, 250) > 0 {
                let count = read(port, &buffer, buffer.count)
                if count > 0 { received.append(contentsOf: buffer[..<count]) }
            }
            let text = String(decoding: received, as: UTF8.self)
            if let range = text.range(of: "Slot 127") {
                if text[range.upperBound...].contains("Select an option") { return text }
                lastSlotSeen = lastSlotSeen ?? .now
                // In case the menu doesn't print its prompt again.
                if let seen = lastSlotSeen, Date.now.timeIntervalSince(seen) > 1.5 { return text }
            }
        }
        throw ButtonError.notResponding
    }
}
