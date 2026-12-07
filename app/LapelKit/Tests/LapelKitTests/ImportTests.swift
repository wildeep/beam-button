import CoreGraphics
import Foundation
import Testing
@testable import LapelKit

struct ImportTests {
    private func fixture(_ name: String) -> URL {
        URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name)")
    }

    private func color(_ image: CGImage, x: Int = 200, y: Int = 200) throws -> [Bool] {
        let rendered = try #require(Picture.render(image, framing: Framing()))
        let bytes = try #require(rendered.dataProvider?.data as Data?)
        let at = y * rendered.bytesPerRow + x * 4
        return (0 ..< 3).map { bytes[at + $0] > 127 }
    }

    private let red = [true, false, false], green = [false, true, false]
    private let blue = [false, false, true], white = [true, true, true]

    @Test func convertsMovies() async throws {
        guard case .movie(let movie) = try await ImportedFile(contentsOf: fixture("colors.mp4")) else {
            Issue.record("not read as a movie")
            return
        }
        #expect(abs(movie.duration - 4) < 0.1)
        let start = try await movie.picture(start: 0, length: 3)
        #expect(start.images.count == 24 && start.milliseconds.allSatisfy { $0 == 125 })
        #expect(try color(start.images[4]) == red)
        #expect(try color(start.images[12]) == green)
        #expect(try color(start.images[20]) == blue)
        #expect(start.convertedFrom != nil)
        let end = try await movie.picture(start: 3.25, length: 3)
        #expect(end.images.count == 6)
        #expect(try color(end.images[0]) == white)
        #expect(try end.frames(framing: Framing()).allSatisfy { $0.jpeg.count < Limits.jpegSize })
    }

    @Test func movieFrameCountsFitTheButton() {
        #expect([0.01, 1, 3, 12].map(Movie.frameCount) == [2, 8, 24, 24])
    }

    @Test func convertsWebP() async throws {
        guard case .picture(let picture) = try await ImportedFile(contentsOf: fixture("red.webp")) else {
            Issue.record("not read as a picture")
            return
        }
        #expect(try color(picture.images[0]) == red)
        #expect(picture.convertedFrom != nil)
    }

    @Test func convertsSVGOnWhite() throws {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">\
        <rect width="20" height="20" fill="#f00"/></svg>
        """
        let picture = try Picture(data: Data(svg.utf8))
        #expect(picture.width == 1600 && picture.height == 1600)
        #expect(try color(picture.images[0], x: 100, y: 100) == red)
        #expect(try color(picture.images[0], x: 300, y: 300) == white)
        #expect(picture.convertedFrom != nil)
    }

    @Test(arguments: [0, 90]) func convertsFirstPageOfPDF(rotation: Int) throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for page in 0 ..< 2 {
            context.beginPDFPage(nil)
            context.setFillColor(red: page == 0 ? 0 : 1, green: 0, blue: page == 0 ? 1 : 0, alpha: 1)
            context.fill(CGRect(x: 50, y: 25, width: 100, height: 50))
            context.endPDFPage()
        }
        context.closePDF()
        var file = data as Data
        if rotation != 0 {
            // Readers rebuild the table of offsets that this edit breaks.
            let text = try #require(String(data: file, encoding: .isoLatin1))
                .replacing("/Type /Page ", with: "/Type /Page /Rotate \(rotation) ")
            file = try #require(text.data(using: .isoLatin1))
        }
        let picture = try Picture(data: file)
        #expect(picture.images.count == 1)
        #expect(rotation == 0 ? picture.width > picture.height : picture.width < picture.height)
        #expect(try color(picture.images[0]) == blue)
        #expect(try color(picture.images[0], x: rotation == 0 ? 200 : 20, y: rotation == 0 ? 20 : 200) == white)
    }

    @Test func offersConversionOnlyWhenNeeded() {
        #expect(Picture.conversion(from: .jpeg, isAnimated: false) == nil)
        #expect(Picture.conversion(from: .heic, isAnimated: false) == nil)
        #expect(Picture.conversion(from: .gif, isAnimated: true) == nil)
        #expect(Picture.conversion(from: .png, isAnimated: true) != nil)
        #expect(Picture.conversion(from: .webP, isAnimated: true) != nil)
        #expect(Picture.conversion(from: .bmp, isAnimated: false) != nil)
    }

    @Test func refusesFilesItCannotConvert() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["broken.mp4", "broken.pdf", "notes.txt", "broken.svg"] {
            let url = folder.appending(path: name)
            try Data((name == "broken.pdf" ? "%PDF-1.4 no" : "no").utf8).write(to: url)
            await #expect(throws: ButtonError.unusablePicture) { try await ImportedFile(contentsOf: url) }
        }
    }
}
