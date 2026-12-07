import Foundation

/// A connection to a button, real or simulated.
public protocol ButtonTransport: Sendable {
    func read(_ characteristic: Characteristic) async throws -> Data
    func write(_ request: WriteRequest) async throws
    /// Turns on notifications for `transferControl`.
    func startTransferReplies() async throws
    /// Returns the replies received since the last call. If there are none, it
    /// waits up to `milliseconds` for one.
    func transferReplies(waitingUpTo milliseconds: Int) async -> [Data]
    func pause(milliseconds: Int) async
    func disconnect() async
    /// Finishes when the connection ends.
    var connectionEnd: AsyncStream<Never> { get }
}

public enum ButtonError: Error, Equatable {
    case bluetoothOff
    case bluetoothNotAllowed
    case bluetoothUnavailable
    case disconnected
    case notResponding
    case unsupportedButton
    case noRoom
    case tooManyClips
    case clipListUnsafe
    case unusablePicture
    case notStored
    case rejected(code: UInt8)
    case usedInSlideshow
    case onlyItem
    case notFound
    case notDeleted
    case settingNotAccepted
    case canceled
}
