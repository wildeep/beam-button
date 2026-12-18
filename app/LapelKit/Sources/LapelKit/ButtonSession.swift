import Foundation
import Synchronization

/// Lets the interface cancel an upload. The session stops at the next safe
/// point instead of cutting off a transfer.
public final class UploadCancellation: Sendable {
    private let flag = Mutex(false)
    public init() {}
    public func cancel() { flag.withLock { $0 = true } }
    public var isCanceled: Bool { flag.withLock { $0 } }
}

/// Everything that the app can do with a connected button. Operations run one
/// at a time, in the order that they're called.
public actor ButtonSession {
    private let transport: any ButtonTransport
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init(transport: any ButtonTransport) {
        self.transport = transport
    }

    public nonisolated var connectionEnd: AsyncStream<Never> { transport.connectionEnd }

    public func disconnect() async {
        await transport.disconnect()
    }

    // MARK: Reading

    public func contents() async throws -> ButtonContents {
        try await exclusively { try await self.readContents() }
    }

    public func activeID() async throws -> ContentID? {
        try await exclusively { ContentID(try await self.transport.read(.activeContent)) }
    }

    public func battery() async throws -> Int {
        try await exclusively { Int(try await self.byte(.battery)) }
    }

    public func settings() async throws -> ButtonSettings {
        try await exclusively { try await self.readSettings() }
    }

    private func readSettings() async throws -> ButtonSettings {
        var settings = ButtonSettings()
        settings.brightness = Int(try await byte(.brightness))
        settings.autoAdjust = try await byte(.autoAdjust) == 1
        settings.dimLevel = Int(try await byte(.dimLevel))
        settings.autoDim = Int(try await transport.read(.autoDim).littleEndian(UInt16.self))
        settings.autoOff = Int(try await transport.read(.autoOff).littleEndian(UInt16.self))
        return settings
    }

    private func readContents() async throws -> ButtonContents {
        var contents = ButtonContents()
        contents.freeSlots = Int(try await byte(.freeSlots))

        // The button's clip count can be too low, so read every entry.
        var clips: [ContentID: Int] = [:]
        var clipEntries: [ContentID?] = []
        for index in 0 ..< Limits.clips {
            try await write(.clipIndex, [UInt8(index)])
            let id = ContentID(try await transport.read(.clipID))
            clipEntries.append(id)
            if let id { clips[id] = Int(try await byte(.clipFrameCount)) }
        }
        // With a count of 0 or less, the firmware puts a new clip in entry 0
        // without checking that it's empty.
        let clipCount = Int8(bitPattern: try await byte(.clipCount))
        contents.canAddClip = clipCount > 0 || clipEntries[0] == nil

        var seen: Set<ContentID> = []
        for index in 0 ..< min(Int(try await byte(.imageCount)), Limits.slots) {
            try await write(.imageIndex, [UInt8(index)])
            guard let id = ContentID(try await transport.read(.imageID)),
                  seen.insert(id).inserted else { continue }
            contents.items.append(StoredItem(id: id, kind: clips[id].map { .gif(frames: $0) } ?? .image))
        }
        // A clip whose upload failed early has no frames in the image list.
        for id in clipEntries.compactMap({ $0 }) where seen.insert(id).inserted {
            contents.items.append(StoredItem(id: id, kind: .gif(frames: clips[id] ?? 0)))
        }

        contents.items += try await readSlideshows()
        contents.activeID = ContentID(try await transport.read(.activeContent))
        return contents
    }

    private func readSlideshows() async throws -> [StoredItem] {
        let count = Int(Int8(bitPattern: try await byte(.slideshowCount)))
        var shows: [StoredItem] = []
        for index in 0 ..< Limits.slideshows where shows.count < count {
            try await write(.slideshowIndex, [UInt8(index)])
            guard let id = ContentID(try await transport.read(.slideshowID)) else { continue }
            var slides: [ContentID] = []
            for position in 0 ..< min(Int(try await byte(.slideCount)), Limits.slots) {
                try await write(.slideIndex, [UInt8(position)])
                if let slide = ContentID(try await transport.read(.slideID)) { slides.append(slide) }
            }
            shows.append(StoredItem(id: id, kind: .slideshow(slides: slides)))
        }
        return shows
    }

    // MARK: Changing

    public func show(_ id: ContentID) async throws {
        try await exclusively { try await self.write(.activeContent, id.data) }
    }

    /// Applies the values that differ, and returns the settings that the button
    /// then reports. The button ignores values that it doesn't accept, so the
    /// result can differ from the request.
    public func apply(_ new: ButtonSettings, replacing old: ButtonSettings) async throws -> ButtonSettings {
        try await exclusively {
            if new.brightness != old.brightness {
                try await self.write(.brightness, [UInt8(clamping: new.brightness)])
            }
            if new.autoAdjust != old.autoAdjust {
                try await self.write(.autoAdjust, [new.autoAdjust ? 1 : 0])
            }
            if new.dimLevel != old.dimLevel {
                try await self.write(.dimLevel, [UInt8(clamping: new.dimLevel)])
            }
            if new.autoDim != old.autoDim {
                try await self.write(.autoDim, Data(littleEndian: UInt16(clamping: new.autoDim)))
            }
            if new.autoOff != old.autoOff {
                try await self.write(.autoOff, Data(littleEndian: UInt16(clamping: new.autoOff)))
            }
            return try await self.readSettings()
        }
    }

    /// Deletes one item. Reads the button's contents first, so a stale list in
    /// the app can't delete the wrong thing.
    public func delete(_ id: ContentID) async throws {
        try await exclusively {
            let contents = try await self.readContents()
            guard let item = contents.items.first(where: { $0.id == id }) else {
                throw ButtonError.notFound
            }
            guard contents.slideshows(using: id).isEmpty else { throw ButtonError.usedInSlideshow }
            // A slideshow reports the ID of the slide on display, not its own.
            var mustSwitch = contents.activeID == id
            if case .slideshow(let slides) = item.kind, let active = contents.activeID {
                mustSwitch = slides.contains(active)
            }
            if mustSwitch {
                let next = contents.items.first {
                    if case .slideshow = $0.kind { false } else { $0.id != id }
                }
                guard let next else { throw ButtonError.onlyItem }
                try await self.write(.activeContent, next.id.data)
            }
            try await self.remove(item)
        }
    }

    private func remove(_ item: StoredItem) async throws {
        try await transport.write(.deletion(of: item))
        // Erasing a GIF takes about 0.3 s per frame.
        for _ in 0 ..< 30 {
            await transport.pause(milliseconds: 300)
            if try await !isStored(item) { return }
        }
        throw ButtonError.notDeleted
    }

    private func isStored(_ item: StoredItem) async throws -> Bool {
        if case .slideshow = item.kind {
            return try await readSlideshows().contains { $0.id == item.id }
        }
        try await write(.lookUp, item.id.data)
        return try await transport.read(.lookUp).first != 0xFF
    }

    // MARK: Uploading

    /// Uploads an image (one frame) or a GIF, and shows it.
    ///
    /// If the upload is canceled or the button rejects a picture, the session
    /// ends the transfer, shows the earlier content, and deletes what was
    /// stored under the new ID.
    ///
    /// `unusableSlots` is how many of the free slots that the button reports
    /// are orphaned, as a `SlotTable` counts them.
    public func upload(_ frames: [Frame], as id: ContentID, unusableSlots: Int = 0,
                       cancellation: UploadCancellation,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let plan = try UploadPlan(frames: frames, id: id)
        try await exclusively {
            let before = try await self.readContents()
            let isClip = frames.count > 1
            guard !before.items.contains(where: { $0.id == id }) else {
                throw ButtonError.rejected(code: 2)
            }
            guard before.freeSlots - unusableSlots >= frames.count else { throw ButtonError.noRoom }
            if isClip {
                let clips = before.items.filter { if case .gif = $0.kind { true } else { false } }
                guard clips.count < Limits.clips else { throw ButtonError.tooManyClips }
                guard before.canAddClip else { throw ButtonError.clipListUnsafe }
            }
            if cancellation.isCanceled { throw ButtonError.canceled }

            let item = StoredItem(id: id, kind: isClip ? .gif(frames: frames.count) : .image)
            let total = Double(plan.pictures.reduce(0) { $0 + $1.count })
            var done = 0.0
            do {
                try await self.run(plan.start)
                for picture in plan.pictures {
                    if cancellation.isCanceled { throw ButtonError.canceled }
                    for step in picture {
                        try await self.run([step])
                        done += 1
                        progress(done / total)
                    }
                }
                try await self.run(plan.end)
                try await self.write(.configID, Data(littleEndian: UInt32(Date.now.timeIntervalSince1970)),
                                     delay: 250)
                // A decoding error can arrive after the last message.
                try self.check(await self.transport.transferReplies(waitingUpTo: 0))
                guard try await self.isStored(item) else { throw ButtonError.notStored }
                if cancellation.isCanceled { throw ButtonError.canceled }
                try await self.write(.activeContent, id.data)
            } catch let error as ButtonError where error != .disconnected && error != .notResponding {
                try await self.undo(item, plan: plan, showing: before.activeID)
                throw error
            }
        }
    }

    private func undo(_ item: StoredItem, plan: UploadPlan, showing earlier: ContentID?) async throws {
        for case .write(let request, let delay) in plan.end {
            await transport.pause(milliseconds: delay)
            try await transport.write(request)
        }
        // Ignore replies here: after an error, the button rejects the rest.
        _ = await transport.transferReplies(waitingUpTo: 500)
        if let earlier { try await write(.activeContent, earlier.data) }
        let contents = try await readContents()
        if contents.items.contains(where: { $0.id == item.id }) { try await remove(item) }
    }

    private func run(_ steps: [UploadPlan.Step]) async throws {
        for step in steps {
            switch step {
            case .startNotifications:
                try await transport.startTransferReplies()
            case .checkSegmentSize:
                let size = try await transport.read(.segmentSize).littleEndian(UInt32.self)
                guard size == UploadPlan.segmentSize else { throw ButtonError.unsupportedButton }
            case .write(let request, let delay):
                if delay > 0 { await transport.pause(milliseconds: delay) }
                try await transport.write(request)
                // Some messages get no reply, so don't insist on one.
                let wait = request.characteristic == .transferControl ? 500 : 0
                try check(await transport.transferReplies(waitingUpTo: wait))
            }
        }
    }

    private func check(_ replies: [Data]) throws {
        guard let code = replies.compactMap(\.first).first(where: { $0 != 0 }) else { return }
        throw code == 7 ? ButtonError.noRoom : ButtonError.rejected(code: code)
    }

    // MARK: Helpers

    private func byte(_ characteristic: Characteristic) async throws -> UInt8 {
        guard let byte = try await transport.read(characteristic).first else {
            throw ButtonError.unsupportedButton
        }
        return byte
    }

    private func write(_ characteristic: Characteristic, _ bytes: some Sequence<UInt8>,
                       delay: Int = 0) async throws {
        let request = try WriteRequest(characteristic, Data(bytes))
        if delay > 0 { await transport.pause(milliseconds: delay) }
        try await transport.write(request)
    }

    private func exclusively<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        if isBusy {
            await withCheckedContinuation { waiting.append($0) }
        }
        isBusy = true
        defer {
            if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() }
        }
        return try await body()
    }
}
