import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PixelSize: Equatable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public static let zero = PixelSize(width: 0, height: 0)

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var isEmpty: Bool {
        width <= 0 || height <= 0
    }

    public var cgSize: CGSize {
        CGSize(width: width, height: height)
    }
}

public enum ImageSourceError: LocalizedError, Equatable {
    case notRegularFile(URL)
    case cannotOpen(URL)
    case invalidDimensions(URL)
    case cannotDecode(URL)
    case colorConversionFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .notRegularFile(let url):
            return "Failed to open image '\(url.path)': not a regular file"
        case .cannotOpen(let url):
            return "Failed to open image '\(url.path)': unsupported or unreadable file"
        case .invalidDimensions(let url):
            return "Failed to probe image '\(url.path)': invalid or missing image dimensions"
        case .cannotDecode(let url):
            return "Failed to decode image '\(url.path)': unsupported or invalid image data"
        case .colorConversionFailed(let url):
            return "Failed to convert color profile for '\(url.path)'"
        }
    }
}

public enum ImageSource {
    public static func normalizedInputURL(for rawPathOrURL: String) -> URL? {
        let trimmed = rawPathOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        if let parsed = URL(string: trimmed), parsed.isFileURL {
            return parsed.standardizedFileURL
        }
        return URL(fileURLWithPath: trimmed).standardizedFileURL
    }

    public static func canonicalURL(for url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    public static func supportedImageUTTypes() -> [UTType] {
        guard let identifiers = CGImageSourceCopyTypeIdentifiers() as? [String] else {
            return [.image]
        }

        var seen = Set<UTType>()
        var types: [UTType] = []
        for identifier in identifiers {
            if let type = UTType(identifier), seen.insert(type).inserted {
                types.append(type)
            }
        }
        return types.isEmpty ? [.image] : types
    }

    public static func probeImageSize(at url: URL) throws -> PixelSize {
        let resolved = try validateRegularFile(url)
        guard let source = CGImageSourceCreateWithURL(resolved as CFURL, nil) else {
            throw ImageSourceError.cannotOpen(url)
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientationRaw = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationRaw) ?? .up

        var width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        var height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0

        if width <= 0 || height <= 0 {
            guard let fallbackImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw ImageSourceError.invalidDimensions(url)
            }
            width = fallbackImage.width
            height = fallbackImage.height
        }

        if orientation.swapsDimensions {
            swap(&width, &height)
        }

        let size = PixelSize(width: width, height: height)
        guard !size.isEmpty else {
            throw ImageSourceError.invalidDimensions(url)
        }
        return size
    }

    public static func decodeImage(at url: URL, applyColorProfile: Bool) throws -> CGImage {
        let resolved = try validateRegularFile(url)
        return try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(resolved as CFURL, nil) else {
                throw ImageSourceError.cannotOpen(url)
            }

            let decodeOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let decoded = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary) else {
                throw ImageSourceError.cannotDecode(url)
            }

            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let orientationRaw = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
            let orientation = CGImagePropertyOrientation(rawValue: orientationRaw) ?? .up

            let profileAdjusted = try applyColorMode(to: decoded, applyColorProfile: applyColorProfile, sourceURL: url)
            return try applyOrientation(orientation, to: profileAdjusted, sourceURL: url)
        }
    }

    public static func decodeDisplayImage(
        at url: URL,
        maxPixelSize: Int,
        applyColorProfile: Bool
    ) throws -> CGImage {
        let resolved = try validateRegularFile(url)
        let probed = try probeImageSize(at: resolved)
        let nativeMax = max(probed.width, probed.height)
        if maxPixelSize <= 0 || nativeMax <= maxPixelSize {
            return try decodeImage(at: resolved, applyColorProfile: applyColorProfile)
        }

        return try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(resolved as CFURL, nil) else {
                throw ImageSourceError.cannotOpen(url)
            }

            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCache: false,
                kCGImageSourceShouldCacheImmediately: true,
            ]

            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
                return try applyColorMode(to: thumbnail, applyColorProfile: applyColorProfile, sourceURL: url)
            }

            return try decodeImage(at: resolved, applyColorProfile: applyColorProfile)
        }
    }

    public static func makeDownscaledPreview(from image: CGImage, maxPixelSize: Int = 1024) -> CGImage? {
        let width = image.width
        let height = image.height
        let longest = max(width, height)
        guard longest > maxPixelSize, maxPixelSize > 0 else {
            return image
        }

        let scale = Double(maxPixelSize) / Double(longest)
        let outW = max(1, Int((Double(width) * scale).rounded()))
        let outH = max(1, Int((Double(height) * scale).rounded()))

        return autoreleasepool {
            let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
            let cs = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? srgb
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let ctx = CGContext(
                data: nil,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: bitmapInfo
            ) ?? CGContext(
                data: nil,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: srgb,
                bitmapInfo: bitmapInfo
            )
            guard let ctx else { return nil }
            ctx.interpolationQuality = .medium
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: outW, height: outH))
            return ctx.makeImage()
        }
    }

    private static func validateRegularFile(_ url: URL) throws -> URL {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey]),
              values.isRegularFile == true else {
            throw ImageSourceError.notRegularFile(url)
        }
        return resolved
    }

    private static func applyColorMode(
        to image: CGImage,
        applyColorProfile: Bool,
        sourceURL: URL
    ) throws -> CGImage {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        if applyColorProfile {
            if image.colorSpace == nil {
                return image.copy(colorSpace: srgb) ?? image
            }
            return image
        }

        // Raw mode: reinterpret stored channel values as standard sRGB / gamma 2.2 gray without profile conversion.
        switch image.colorSpace?.model {
        case .monochrome:
            let gray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
            return image.copy(colorSpace: gray) ?? image
        case .rgb, .none:
            return image.copy(colorSpace: srgb) ?? image
        default:
            return try rasterizeIntoSRGB(image, sourceURL: sourceURL)
        }
    }

    private static func rasterizeIntoSRGB(_ image: CGImage, sourceURL: URL) throws -> CGImage {
        let width = image.width
        let height = image.height
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImageSourceError.colorConversionFailed(sourceURL)
        }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else {
            throw ImageSourceError.colorConversionFailed(sourceURL)
        }
        return result
    }

    private static func applyOrientation(
        _ orientation: CGImagePropertyOrientation,
        to image: CGImage,
        sourceURL: URL
    ) throws -> CGImage {
        if orientation == .up {
            return image
        }

        let rawWidth = image.width
        let rawHeight = image.height
        let outWidth = orientation.swapsDimensions ? rawHeight : rawWidth
        let outHeight = orientation.swapsDimensions ? rawWidth : rawHeight

        let context = makeCompatibleContext(for: image, width: outWidth, height: outHeight)
        guard let context else {
            throw ImageSourceError.cannotDecode(sourceURL)
        }

        let rw = CGFloat(rawWidth)
        let rh = CGFloat(rawHeight)

        switch orientation {
        case .up:
            break
        case .upMirrored:
            context.translateBy(x: rw, y: 0)
            context.scaleBy(x: -1, y: 1)
        case .down:
            context.translateBy(x: rw, y: rh)
            context.rotate(by: .pi)
        case .downMirrored:
            context.translateBy(x: 0, y: rh)
            context.scaleBy(x: 1, y: -1)
        case .leftMirrored:
            context.translateBy(x: rh, y: rw)
            context.scaleBy(x: -1, y: 1)
            context.rotate(by: -.pi / 2)
        case .right:
            context.translateBy(x: 0, y: rw)
            context.rotate(by: -.pi / 2)
        case .rightMirrored:
            context.scaleBy(x: -1, y: 1)
            context.rotate(by: .pi / 2)
        case .left:
            context.translateBy(x: rh, y: 0)
            context.rotate(by: .pi / 2)
        }

        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: rw, height: rh))

        guard let oriented = context.makeImage() else {
            throw ImageSourceError.cannotDecode(sourceURL)
        }
        return oriented
    }

    private static func makeCompatibleContext(for image: CGImage, width: Int, height: Int) -> CGContext? {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let targetColorSpace: CGColorSpace
        if let cs = image.colorSpace, cs.model == .rgb {
            targetColorSpace = cs
        } else {
            targetColorSpace = srgb
        }

        let bitmapInfo8 = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        if image.bitsPerComponent > 8 {
            #if _endian(little)
            let order16 = CGBitmapInfo.byteOrder16Little.rawValue
            #else
            let order16 = CGBitmapInfo.byteOrder16Big.rawValue
            #endif
            let bitmapInfo16 = CGImageAlphaInfo.premultipliedLast.rawValue | order16
            if let ctx16 = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 16,
                bytesPerRow: 0,
                space: targetColorSpace,
                bitmapInfo: bitmapInfo16
            ) {
                return ctx16
            }
        }

        if let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: targetColorSpace,
            bitmapInfo: bitmapInfo8
        ) {
            return ctx
        }

        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: bitmapInfo8
        )
    }
}

private extension CGImagePropertyOrientation {
    var swapsDimensions: Bool {
        switch self {
        case .leftMirrored, .right, .rightMirrored, .left:
            return true
        default:
            return false
        }
    }
}
