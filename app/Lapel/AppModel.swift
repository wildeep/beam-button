import LapelKit
import SwiftUI

/// The system's QuickDraw headers also define a `Picture`.
typealias Picture = LapelKit.Picture

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    enum Phase { case disconnected, searching, loading, connected }

    struct Upload {
        let name: String
        let preview: CGImage?
        var progress = 0.0
        let cancellation = UploadCancellation()
        var isCanceling = false
    }

    /// A message for an alert, about an action that the user started.
    struct Problem: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private(set) var phase = Phase.disconnected
    /// Why the last connection ended or failed. Shown in the window, not in an
    /// alert, because it needs no decision.
    private(set) var connectionProblem: Problem?
    private(set) var contents = ButtonContents()
    private(set) var battery: Int?
    private(set) var upload: Upload?
    private(set) var isWorking = false
    let library: Library
    var settings = ButtonSettings()
    private var settingsOnButton = ButtonSettings()

    var selection: ContentID?
    var isChoosingFiles = false
    var itemToDelete: StoredItem?
    var problem: Problem?
    /// Pictures waiting to be positioned. The first one is in the sheet.
    var imports: [PendingImport] = []

    /// The button's slot table from the last time it was plugged in with a data
    /// cable. It tells orphaned slots apart from free ones.
    private(set) var slotTable: SlotTable?
    private(set) var slotTableDate: Date?
    /// Whether the button is plugged in with a data cable.
    private(set) var isOnUSB = false
    private var needsSlotTable = true

    let isSimulated: Bool
    private var session: ButtonSession?
    private var connection: Task<Void, Never>?
    private var uploadTask: Task<Void, Never>?
    private var isSavingSettings = false

    private init() {
        isSimulated = ProcessInfo.processInfo.arguments.contains("--simulated-button")
        library = Library(isSimulated: isSimulated)
        if !isSimulated {
            loadSlotTable()
            Task { await watchUSB() }
        }
    }

    var selectedItem: StoredItem? { contents.items.first { $0.id == selection } }
    /// Whether commands that change the button are available.
    var canChange: Bool { phase == .connected && upload == nil && !isWorking }
    var canShowSelection: Bool { canChange && selectedItem != nil && !isShowing(selectedItem) }
    var canDeleteSelection: Bool { canChange && selectedItem != nil }

    /// Free slots that uploads can use: the empty slots in the slot table.
    /// Without one, it's the button's own count, which can include orphaned
    /// slots.
    var usableSlots: Int { slotTable.map { min($0.emptySlots, contents.freeSlots) } ?? contents.freeSlots }
    /// Slots that the button counts as free but that hold old data, which
    /// uploads can't use. 0 without a slot table.
    var orphanedSlots: Int { contents.freeSlots - usableSlots }

    func isShowing(_ item: StoredItem?) -> Bool {
        item != nil && item?.id == contents.activeID
    }

    func name(of item: StoredItem) -> String {
        library.name(of: item.id) ?? item.typeName
    }

    // MARK: Connection

    func connect() {
        guard phase == .disconnected else { return }
        phase = .searching
        connectionProblem = nil
        connection = Task {
            do {
                let transport: any ButtonTransport
                if isSimulated {
                    try await Task.sleep(for: .seconds(1))
                    transport = SimulatedButton()
                } else {
                    transport = try await BluetoothTransport.connect()
                }
                let session = ButtonSession(transport: transport)
                guard !Task.isCancelled else { return await session.disconnect() }
                self.session = session
                phase = .loading
                try await load(session)
                phase = .connected
                let polling = Task { await poll(session) }
                for await _ in session.connectionEnd {}
                polling.cancel()
                if self.session != nil { connectionEnded(ButtonError.disconnected) }
            } catch {
                if !Task.isCancelled { connectionEnded(error) }
            }
        }
    }

    func disconnect() {
        let session = session
        self.session = nil
        connection?.cancel()
        phase = .disconnected
        Task { await session?.disconnect() }
    }

    private func connectionEnded(_ error: any Error) {
        let session = session
        self.session = nil
        phase = .disconnected
        connectionProblem = Problem(error, action: "Connect to the Button")
        Task { await session?.disconnect() }
    }

    private func load(_ session: ButtonSession) async throws {
        settingsOnButton = try await session.settings()
        settings = settingsOnButton
        battery = try await session.battery()
        contents = try await session.contents()
        if selectedItem == nil { selection = nil }
    }

    /// Follows presses of the button's own function button. Reading works with
    /// every kind of content; notifications make GIF slideshows stall.
    private func poll(_ session: ButtonSession) async {
        var count = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard canChange, NSApp.occlusionState.contains(.visible) else { continue }
            if let id = try? await session.activeID(), canChange { contents.activeID = id }
            count += 1
            if count % 60 == 0, let level = try? await session.battery() { battery = level }
        }
    }

    // MARK: Commands

    func refresh() { perform("Refresh the Library") { _ in } }

    func showSelection() {
        if let item = selectedItem { show(item) }
    }

    func show(_ item: StoredItem) {
        guard canChange, let session else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await session.show(item.id)
                contents.activeID = try await session.activeID()
            } catch {
                problem = Problem(error, action: "Show “\(name(of: item))”")
            }
        }
    }

    func delete(_ item: StoredItem) {
        let name = name(of: item)
        perform("Delete “\(name)”") { [self] session in
            try await session.delete(item.id)
            library.remove(item.id)
            slotTable?.forget(item.id)
            saveSlotTable()
            if selection == item.id { selection = nil }
        }
    }

    /// Runs one change, and then reads the button's contents again.
    private func perform(_ action: String, _ change: @escaping (ButtonSession) async throws -> Void) {
        guard canChange, let session else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await change(session)
                try await load(session)
            } catch {
                problem = Problem(error, action: action)
            }
        }
    }

    /// Sends the settings on screen to the button. While a slider moves, this
    /// sends the latest value and skips the ones in between.
    func saveSettings() {
        guard phase == .connected, upload == nil, !isSavingSettings, settings != settingsOnButton,
              let session else { return }
        isSavingSettings = true
        Task {
            while settings != settingsOnButton {
                let wanted = settings
                do {
                    settingsOnButton = try await session.apply(wanted, replacing: settingsOnButton)
                    guard settingsOnButton != wanted else { continue }
                    if settings == wanted {
                        settings = settingsOnButton
                        problem = Problem(ButtonError.settingNotAccepted, action: "Change the Setting")
                    }
                } catch {
                    settings = settingsOnButton
                    problem = Problem(error, action: "Change the Setting")
                }
            }
            isSavingSettings = false
        }
    }

    // MARK: Adding

    func open(_ urls: [URL]) {
        Task {
            for url in urls {
                let name = url.deletingPathExtension().lastPathComponent
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                await read(name: name) { try await ImportedFile(contentsOf: url) }
            }
        }
    }

    func add(_ data: Data, name: String) {
        Task { await read(name: name) { .picture(try Picture(data: data)) } }
    }

    private func read(name: String, _ body: @escaping @Sendable () async throws -> ImportedFile) async {
        guard canChange || !imports.isEmpty else { return }
        do {
            switch try await Task.detached(operation: body).value {
            case .picture(let picture):
                imports.append(PendingImport(name: name, picture: picture))
            case .movie(let movie):
                let section = MovieSection(movie: movie)
                let picture = try await section.picture()
                imports.append(PendingImport(name: name, picture: picture, section: section))
            }
        } catch {
            problem = Problem(title: "“\(name)” can’t be added.",
                              message: "Lapel can’t convert this file. Choose a picture, a PDF, or a movie that opens in Preview or QuickTime Player.")
        }
    }

    func startUpload(of pending: PendingImport) {
        guard canChange, let session else { return }
        let picture = pending.chosenPicture(fitting: usableSlots), framing = pending.framing, name = pending.name
        let unusable = orphanedSlots
        let state = Upload(name: name, preview: Picture.render(picture.images[0], framing: framing))
        upload = state
        uploadTask = Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated,
                                                                 reason: "Adding a picture to the button")
            defer {
                ProcessInfo.processInfo.endActivity(activity)
                upload = nil
            }
            do {
                let (frames, previews) = try await Task.detached {
                    (try picture.frames(framing: framing), try picture.previews(framing: framing))
                }.value
                let id = ContentID.random(avoiding: Set(contents.items.map(\.id)))
                try await session.upload(frames, as: id, unusableSlots: unusable, cancellation: state.cancellation) { progress in
                    Task { @MainActor in self.upload?.progress = progress }
                }
                library.add(id, name: name, frames: previews)
                slotTable?.record(id, slots: frames.count)
                saveSlotTable()
                needsSlotTable = true
                try await load(session)
                selection = id
            } catch ButtonError.canceled {
                try? await load(session)
            } catch {
                problem = Problem(error, action: "Add “\(name)”")
                if self.session != nil { try? await load(session) }
            }
        }
    }

    // MARK: USB

    /// Reads the slot table whenever the button is plugged in with a data
    /// cable, and again after an upload while it stays plugged in.
    private func watchUSB() async {
        var retryAfter = Date.distantPast
        while !Task.isCancelled {
            let path = USBButton.path()
            isOnUSB = path != nil
            if path == nil {
                needsSlotTable = true
            } else if let path, needsSlotTable, upload == nil, !isWorking, Date.now >= retryAfter {
                do {
                    slotTable = try await USBButton.slotTable(at: path)
                    slotTableDate = .now
                    needsSlotTable = false
                    saveSlotTable()
                } catch {
                    // Another app might have the port open. Try again later.
                    retryAfter = .now.addingTimeInterval(30)
                }
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private static let slotTableKey = "slotTable", slotTableDateKey = "slotTableDate"

    private func loadSlotTable() {
        let defaults = UserDefaults.standard
        slotTable = defaults.data(forKey: Self.slotTableKey)
            .flatMap { try? JSONDecoder().decode(SlotTable.self, from: $0) }
        slotTableDate = defaults.object(forKey: Self.slotTableDateKey) as? Date
    }

    private func saveSlotTable() {
        let defaults = UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(slotTable), forKey: Self.slotTableKey)
        defaults.set(slotTableDate, forKey: Self.slotTableDateKey)
    }

    func cancelUpload() {
        upload?.cancellation.cancel()
        upload?.isCanceling = true
    }

    func stopUploads() async {
        imports = []
        cancelUpload()
        await uploadTask?.value
    }
}

struct PendingImport: Identifiable {
    let id = UUID()
    var name: String
    var picture: Picture
    var framing = Framing()
    /// For a movie: the part to convert.
    var section: MovieSection?
    /// When not every frame fits on the button: the first frame to add.
    var firstFrame = 0

    /// How many frames to add, when `slots` are free.
    func frameCount(fitting slots: Int) -> Int { max(1, min(picture.images.count, slots)) }

    /// The frames to add: all of them, or the run that starts at `firstFrame`.
    func chosenPicture(fitting slots: Int) -> Picture {
        let count = frameCount(fitting: slots)
        let first = min(firstFrame, picture.images.count - count)
        return count == picture.images.count ? picture : picture.frames(first ..< first + count)
    }
}

struct MovieSection: Equatable {
    let movie: Movie
    var start = 0.0
    var length: Double

    init(movie: Movie) {
        self.movie = movie
        length = min(movie.duration, Movie.defaultSection)
    }

    var longest: Double { min(movie.duration, Movie.longestSection) }
    var latestStart: Double { max(0, movie.duration - length) }

    func picture() async throws -> Picture { try await movie.picture(start: start, length: length) }

    static func == (a: Self, b: Self) -> Bool {
        a.movie === b.movie && a.start == b.start && a.length == b.length
    }
}

extension StoredItem {
    var typeName: String {
        switch kind {
        case .image: "Image"
        case .gif: "GIF"
        case .slideshow: "Slideshow"
        }
    }

    var symbol: String {
        switch kind {
        case .image: "photo"
        case .gif: "photo.stack"
        case .slideshow: "play.rectangle.on.rectangle"
        }
    }
}

extension AppModel.Problem {
    /// `action` completes "Lapel couldn’t …", in lowercase after the first word.
    init(_ error: any Error, action: String) {
        let phrase = action.prefix(1).lowercased() + action.dropFirst()
            .replacing("the Button", with: "the button")
            .replacing("the Library", with: "the library")
            .replacing("the Setting", with: "the setting")
        let reason = switch error as? ButtonError {
        case .bluetoothOff: "Bluetooth is off. Turn it on in System Settings or Control Center, and then try again."
        case .bluetoothNotAllowed: "Allow Lapel in System Settings > Privacy & Security > Bluetooth, and then try again."
        case .bluetoothUnavailable: "This Mac doesn’t support Bluetooth Low Energy."
        case .disconnected: "The connection ended. Keep the button near your Mac, press either of its buttons, and then connect again."
        case .notResponding: "The button stopped responding. Press either of its buttons, and then connect again."
        case .unsupportedButton: "The button doesn’t work the way Lapel expects. It might have different firmware."
        case .noRoom: "The button doesn’t have enough space. Delete an item, and then try again."
        case .tooManyClips: "The button holds at most \(Limits.clips) GIFs. Delete a GIF, and then try again."
        case .clipListUnsafe: "Adding a GIF now could replace one that’s already on the button. You can still add still images."
        case .unusablePicture, .notStored, .rejected: "The button didn’t accept the picture. Your other items aren’t affected."
        case .usedInSlideshow: "A slideshow uses this item. Delete the slideshow first."
        case .onlyItem: "It’s the only item on the button. Add another item first."
        case .notFound: "The item is no longer on the button."
        case .notDeleted: "The button still lists the item. Refresh the library, and then try again."
        case .settingNotAccepted: "The button kept its earlier value."
        case .canceled, nil: "Try again."
        }
        self.init(title: "Lapel couldn’t \(phrase).", message: reason)
    }
}
