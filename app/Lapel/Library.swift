import ImageIO
import LapelKit
import SwiftUI

/// Copies of the pictures that this app added. Pictures can't be copied off the
/// button, so anything else on it has no preview.
@MainActor @Observable
final class Library {
    struct Entry: Codable {
        var name: String
        var milliseconds: [Int]
    }

    private var entries: [ContentID: Entry] = [:]
    @ObservationIgnored private var images: [ContentID: [CGImage]] = [:]
    private let folder: URL

    /// The simulated button gets its own folder, so testing can't change the
    /// pictures that belong to a real one.
    init(isSimulated: Bool) {
        folder = URL.applicationSupportDirectory
            .appending(path: isSimulated ? "Lapel/Simulated Pictures" : "Lapel/Pictures")
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for file in files ?? [] {
            guard let value = UInt64(file.lastPathComponent, radix: 16), let id = ContentID(value),
                  let data = try? Data(contentsOf: file.appending(path: "info.json")) else { continue }
            entries[id] = try? JSONDecoder().decode(Entry.self, from: data)
        }
    }

    func name(of id: ContentID) -> String? { entries[id]?.name }
    func milliseconds(of id: ContentID) -> [Int] { entries[id]?.milliseconds ?? [] }

    func images(of id: ContentID) -> [CGImage] {
        guard let entry = entries[id] else { return [] }
        if let cached = images[id] { return cached }
        let loaded = entry.milliseconds.indices.compactMap { number -> CGImage? in
            let url = location(of: id).appending(path: "\(number).jpg")
            return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        images[id] = loaded
        return loaded
    }

    /// A failure here only costs the preview, so it isn't reported.
    func add(_ id: ContentID, name: String, frames: [Frame]) {
        let entry = Entry(name: name, milliseconds: frames.map(\.milliseconds))
        do {
            try FileManager.default.createDirectory(at: location(of: id), withIntermediateDirectories: true)
            for (number, frame) in frames.enumerated() {
                try frame.jpeg.write(to: location(of: id).appending(path: "\(number).jpg"))
            }
            try JSONEncoder().encode(entry).write(to: location(of: id).appending(path: "info.json"))
            entries[id] = entry
        } catch {
            remove(id)
        }
    }

    func remove(_ id: ContentID) {
        entries[id] = nil
        images[id] = nil
        try? FileManager.default.removeItem(at: location(of: id))
    }

    private func location(of id: ContentID) -> URL {
        folder.appending(path: String(id.value, radix: 16))
    }
}
