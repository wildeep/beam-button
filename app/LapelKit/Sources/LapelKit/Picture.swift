import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How a picture sits in the button's square frame.
public struct Framing: Sendable, Equatable {
    public static let zoomRange = 1.0 ... 4.0

    /// 1 fills the frame with the picture's shorter side.
    public var zoom = 1.0
    /// The picture's offset from the center, as a fraction of the frame's
    /// width. Positive values move the picture right and down.
    public var x = 0.0
    public var y = 0.0

    public init() {}

    /// Keeps the picture covering the whole frame.
    public func clamped(width: Int, height: Int) -> Framing {
        var result = self
        result.zoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let shorter = Double(min(width, height))
        let limitX = max(0, (Double(width) / shorter * result.zoom - 1) / 2)
        let limitY = max(0, (Double(height) / shorter * result.zoom - 1) / 2)
        result.x = min(max(x, -limitX), limitX)
        result.y = min(max(y, -limitY), limitY)
        return result
    }
}

/// A picture file, decoded and ready to position.
public struct Picture: Sendable {
    public let images: [CGImage]
    public let milliseconds: [Int]
    /// The number of frames in the file, which can be more than `images`.
    public let originalFrameCount: Int
    /// The file's format, if it's one that the app should offer to convert.
    public let convertedFrom: String?

    public var isAnimated: Bool { images.count > 1 }
    public var width: Int { images[0].width }
    public var height: Int { images[0].height }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    init(images: [CGImage], milliseconds: [Int], convertedFrom: String?) {
        self.images = images
        self.milliseconds = milliseconds
        self.convertedFrom = convertedFrom
        originalFrameCount = images.count
    }

    /// Some of the frames, in order, each with its own time. One frame makes
    /// a still image.
    public func frames(_ range: Range<Int>) -> Picture {
        let range = range.clamped(to: images.indices)
        guard !range.isEmpty else { return self }
        return Picture(images: Array(images[range]), milliseconds: Array(milliseconds[range]),
                       convertedFrom: convertedFrom)
    }

    public init(data: Data) throws {
        if let page = try Self.pdfPage(data) {
            self.init(images: [page], milliseconds: [0], convertedFrom: Self.describe(.pdf))
            return
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 {
            try self.init(source: source)
            return
        }
        guard let image = try Self.svg(data) else { throw ButtonError.unusablePicture }
        self.init(images: [image], milliseconds: [0], convertedFrom: Self.describe(.svg))
    }

    private init(source: CGImageSource) throws {
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let count = CGImageSourceGetCount(source)
        // Other formats, such as HEIC, can hold extra pictures that aren't
        // animation frames.
        let animates = count > 1 && Self.animatedTypes.contains(type?.identifier)
        convertedFrom = Self.conversion(from: type, isAnimated: animates)

        if animates {
            let groups = Self.frameGroups(count: count, limit: Limits.framesPerClip.upperBound)
            let delays = (0 ..< count).map { Self.delay(source, $0) }
            images = try groups.map { try Self.image(source, $0.lowerBound) }
            milliseconds = groups.map { $0.reduce(0) { $0 + delays[$1] } }
            originalFrameCount = count
        } else {
            var index = CGImageSourceGetPrimaryImageIndex(source)
            if type == .ico || type == .icns {  // The same icon in several sizes
                index = (0 ..< count).max { Self.width(source, $0) < Self.width(source, $1) } ?? index
            }
            images = [try Self.image(source, index)]
            milliseconds = [0]
            originalFrameCount = 1
        }
    }

    private static let animatedTypes: Set<String?> = [
        UTType.gif.identifier, UTType.png.identifier, UTType.webP.identifier, "public.heics", "public.avis",
    ]

    private static func width(_ source: CGImageSource, _ index: Int) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        return properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
    }

    /// Splits the frames into at most `limit` even groups. The app shows the
    /// first frame of each group for the whole group's time.
    static func frameGroups(count: Int, limit: Int) -> [Range<Int>] {
        let groups = min(count, limit)
        return (0 ..< groups).map { $0 * count / groups ..< ($0 + 1) * count / groups }
    }

    private static func image(_ source: CGImageSource, _ index: Int) throws -> CGImage {
        // Applies the orientation tag, and limits the memory that large photos
        // need. 1600 pixels is enough for 4× zoom on a 400-pixel display.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Double ?? 1
        let height = properties?[kCGImagePropertyPixelHeight] as? Double ?? 1
        let ratio = max(width, height) / max(1, min(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(min(1600 * ratio, 8000)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        else { throw ButtonError.unusablePicture }
        return image
    }

    private static func delay(_ source: CGImageSource, _ index: Int) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let formats: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
        ]
        for (dictionary, unclamped, clamped) in formats {
            guard let values = properties?[dictionary] as? [CFString: Any] else { continue }
            for key in [unclamped, clamped] {
                if let seconds = values[key] as? Double, seconds > 0 {
                    return Int((seconds * 1000).rounded())
                }
            }
        }
        return 100
    }

    /// Draws one image as the button shows it.
    public static func render(_ image: CGImage, framing: Framing, upsideDown: Bool = false) -> CGImage? {
        let size = Double(Limits.pixels)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Limits.pixels, height: Limits.pixels,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        // Transparent areas become black, which is dark on the AMOLED display.
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .high
        if upsideDown {
            context.translateBy(x: size, y: size)
            context.rotate(by: .pi)
        }
        let framing = framing.clamped(width: image.width, height: image.height)
        let scale = size / Double(min(image.width, image.height)) * framing.zoom
        let width = Double(image.width) * scale, height = Double(image.height) * scale
        // Core Graphics counts y from the bottom.
        context.draw(image, in: CGRect(x: (size - width) / 2 + framing.x * size,
                                       y: (size - height) / 2 - framing.y * size,
                                       width: width, height: height))
        return context.makeImage()
    }

    /// The JPEGs to send. The button shows pictures upside down, so each one is
    /// rotated. The quality matches the official app's.
    public func frames(framing: Framing) throws -> [Frame] {
        try jpegs(framing: framing, upsideDown: true, quality: isAnimated ? 0.55 : 0.85)
    }

    /// Upright copies for the app's library.
    public func previews(framing: Framing) throws -> [Frame] {
        try jpegs(framing: framing, upsideDown: false, quality: 0.85)
    }

    private func jpegs(framing: Framing, upsideDown: Bool, quality: Double) throws -> [Frame] {
        try zip(images, milliseconds).map { image, milliseconds in
            let data = NSMutableData()
            guard let rendered = Self.render(image, framing: framing, upsideDown: upsideDown),
                  let destination = CGImageDestinationCreateWithData(
                    data, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw ButtonError.unusablePicture }
            let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            CGImageDestinationAddImage(destination, rendered, options)
            guard CGImageDestinationFinalize(destination) else { throw ButtonError.unusablePicture }
            return Frame(jpeg: data as Data, milliseconds: milliseconds)
        }
    }
}
