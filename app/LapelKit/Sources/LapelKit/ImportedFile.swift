import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// A file that the user wants to add, in any format that Lapel can convert.
public enum ImportedFile: Sendable {
    case picture(Picture)
    case movie(Movie)

    /// The types to offer in a file picker. SVG counts as an image.
    public static let types: [UTType] = [.image, .pdf, .movie]

    public init(contentsOf url: URL) async throws {
        let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
        if let type, type.conforms(to: .movie) {
            self = .movie(try await Movie(contentsOf: url))
        } else {
            self = .picture(try Picture(contentsOf: url))
        }
    }
}

/// A movie, from which the user picks a section to convert to a GIF.
public final class Movie: Sendable {
    /// The button can't play more frames per second than this.
    static let framesPerSecond = 8.0
    /// Longer sections leave too few frames per second to look like motion.
    public static let longestSection = 12.0
    /// The longest section that plays at the full frame rate.
    public static let defaultSection = Double(Limits.framesPerClip.upperBound) / framesPerSecond

    /// In seconds.
    public let duration: Double
    public let format: String
    private let url: URL
    private let hasScopedAccess: Bool
    private let maximumSize: CGSize

    public init(contentsOf url: URL) async throws {
        // The frames are read later, while the user picks a section.
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        do {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first
            else { throw ButtonError.unusablePicture }
            let size = try await track.load(.naturalSize)
            let seconds = try await asset.load(.duration).seconds
            guard size.width > 0, size.height > 0, seconds.isFinite, seconds > 0
            else { throw ButtonError.unusablePicture }
            // At most 800 pixels on the shorter side, and 3200 on the longer.
            let ratio = max(size.width, size.height) / min(size.width, size.height)
            let longest = min(800 * ratio, 3200)
            maximumSize = CGSize(width: longest, height: longest)
            duration = seconds
        } catch {
            if hasScopedAccess { url.stopAccessingSecurityScopedResource() }
            throw ButtonError.unusablePicture
        }
        self.url = url
        self.hasScopedAccess = hasScopedAccess
        format = Picture.describe(try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
    }

    deinit {
        if hasScopedAccess { url.stopAccessingSecurityScopedResource() }
    }

    static func frameCount(seconds: Double) -> Int {
        let range = Limits.framesPerClip
        return min(max(Int((seconds * framesPerSecond).rounded()), range.lowerBound), range.upperBound)
    }

    /// Evenly spaced frames from one section. They play at the movie's speed.
    public func picture(start: Double, length: Double) async throws -> Picture {
        let start = min(max(start, 0), duration)
        let length = min(length, duration - start)
        guard length > 0 else { throw ButtonError.unusablePicture }
        let count = Self.frameCount(seconds: length)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)

        var images: [CGImage] = []
        for number in 0 ..< count {
            try Task.checkCancellation()
            let time = CMTime(seconds: start + length * Double(number) / Double(count), preferredTimescale: 600)
            if let image = try? await generator.image(at: time).image {
                images.append(image)
            } else if let last = images.last {
                images.append(last)  // The video track can end before the sound.
            } else {
                try Task.checkCancellation()
                throw ButtonError.unusablePicture
            }
        }
        let each = Int((length * 1000 / Double(count)).rounded())
        return Picture(images: images, milliseconds: Array(repeating: each, count: count), convertedFrom: format)
    }
}

extension Picture {
    /// Formats that are common enough to add without mentioning a conversion.
    /// The button itself gets JPEGs in every case.
    private static let commonTypes: [UTType] = [.jpeg, .png, .gif, .heic, .heif, .tiff]

    /// What to call the file's format if the app should offer to convert it.
    static func conversion(from type: UTType?, isAnimated: Bool) -> String? {
        if let type, isAnimated ? type == .gif : commonTypes.contains(type) { return nil }
        return isAnimated && type == .png ? "animated PNG image" : describe(type)
    }

    /// For example, "WebP image" or "MPEG-4 movie".
    static func describe(_ type: UTType?) -> String {
        type?.localizedDescription ?? type?.preferredFilenameExtension?.uppercased() ?? "unknown format"
    }

    /// The first page of a PDF.
    static func pdfPage(_ data: Data) throws -> CGImage? {
        guard data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil else { return nil }
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              document.isUnlocked, let page = document.page(at: 1) else { throw ButtonError.unusablePicture }
        let box = page.getBoxRect(.cropBox)
        let isSideways = page.rotationAngle % 180 != 0
        let size = isSideways ? CGSize(width: box.height, height: box.width) : box.size
        return try draw(size) { context, scale in
            context.scaleBy(x: scale, y: scale)
            // This transform never enlarges, so the scale is applied first.
            context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                         rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
        }
    }

    /// ImageIO can't read SVG, but AppKit can.
    static func svg(_ data: Data) throws -> CGImage? {
        guard data.range(of: Data("<svg".utf8)) != nil, let image = NSImage(data: data) else { return nil }
        return try draw(image.size) { context, scale in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            image.draw(in: CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Draws on white, because these formats often hold black shapes without a
    /// background.
    private static func draw(_ size: CGSize, _ body: (CGContext, Double) -> Void) throws -> CGImage {
        guard size.width > 0, size.height > 0 else { throw ButtonError.unusablePicture }
        let scale = min(1600 / min(size.width, size.height), 8000 / max(size.width, size.height))
        let width = max(1, Int(size.width * scale)), height = max(1, Int(size.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ButtonError.unusablePicture }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        body(context, scale)
        guard let image = context.makeImage() else { throw ButtonError.unusablePicture }
        return image
    }
}
