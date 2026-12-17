import CoreGraphics
import CrmgrSSIM
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ComparisonResult: @unchecked Sendable {
    public let heatmap: CGImage
    public let ssim: Double

    public init(heatmap: CGImage, ssim: Double) {
        self.heatmap = heatmap
        self.ssim = ssim
    }
}

public enum ImageComparisonError: LocalizedError, Equatable {
    case emptyImage
    case dimensionMismatch
    case cancelled
    case bufferAllocationFailed
    case ssimFailed(Int32)
    case nonFiniteResult
    case pngWriteFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .emptyImage:
            return "Comparison request has empty images"
        case .dimensionMismatch:
            return "Selected image dimensions differ"
        case .cancelled:
            return "Comparison was cancelled"
        case .bufferAllocationFailed:
            return "Could not allocate SSIM buffers"
        case .ssimFailed(let code):
            return "SSIM computation failed with status \(code)"
        case .nonFiniteResult:
            return "SSIM produced a non-finite value"
        case .pngWriteFailed(let url):
            return "Failed to export heatmap to '\(url.path)'"
        }
    }
}

public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

public enum ImageComparison {
    private static let lumaRed = 19595
    private static let lumaGreen = 38470
    private static let lumaBlue = 7471
    private static let lumaRounding = 32768

    private struct RGBStop {
        let r: Double
        let g: Double
        let b: Double
    }

    private static let palette: [RGBStop] = [
        RGBStop(r: 0.0, g: 0.0, b: 0.0),
        RGBStop(r: 0.0, g: 0.0, b: 1.0),
        RGBStop(r: 0.0, g: 1.0, b: 1.0),
        RGBStop(r: 0.0, g: 1.0, b: 0.0),
        RGBStop(r: 1.0, g: 1.0, b: 0.0),
        RGBStop(r: 1.0, g: 0.0, b: 0.0),
        RGBStop(r: 1.0, g: 0.0, b: 1.0),
        RGBStop(r: 0.5, g: 0.5, b: 1.0),
        RGBStop(r: 1.0, g: 0.5, b: 0.5),
        RGBStop(r: 1.0, g: 1.0, b: 0.5),
        RGBStop(r: 1.0, g: 1.0, b: 1.0),
        RGBStop(r: 1.0, g: 1.0, b: 1.0),
    ]

    private static let heatmapLUT: [(UInt8, UInt8, UInt8)] = {
        func channel(_ value: Double) -> UInt8 {
            let clamped = min(max(value, 0.0), 1.0)
            return UInt8(clamping: Int((clamped.squareRoot() * 255.0).rounded()))
        }

        var result: [(UInt8, UInt8, UInt8)] = []
        result.reserveCapacity(256)
        for index in 0..<256 {
            let level = Double(index) / 255.0
            let position = level * Double(palette.count - 1)
            let paletteIndex = min(Int(position), palette.count - 2)
            let blend = position - Double(paletteIndex)
            let low = palette[paletteIndex]
            let high = palette[paletteIndex + 1]
            result.append((
                channel(low.r + (high.r - low.r) * blend),
                channel(low.g + (high.g - low.g) * blend),
                channel(low.b + (high.b - low.b) * blend)
            ))
        }
        return result
    }()

    public static func compare(
        firstImage: CGImage,
        secondImage: CGImage,
        cancellation: CancellationFlag = CancellationFlag()
    ) throws -> ComparisonResult {
        try autoreleasepool {
            let width = firstImage.width
            let height = firstImage.height
            guard width > 0, height > 0, secondImage.width > 0, secondImage.height > 0 else {
                throw ImageComparisonError.emptyImage
            }
            guard width == secondImage.width, height == secondImage.height else {
                throw ImageComparisonError.dimensionMismatch
            }

            var firstLuminance = try toLuminance(firstImage, cancellation: cancellation)
            var secondLuminance = try toLuminance(secondImage, cancellation: cancellation)
            if cancellation.isCancelled {
                throw ImageComparisonError.cancelled
            }

            let pixelCount = width * height
            var ssimMap = [Float](repeating: 0.0, count: pixelCount)
            var score: Float = 0.0
            let threadCount = UInt32(max(1, ProcessInfo.processInfo.activeProcessorCount / 2))

            let status: Int32 = firstLuminance.withUnsafeBufferPointer { ptrA in
                secondLuminance.withUnsafeBufferPointer { ptrB in
                    ssimMap.withUnsafeMutableBufferPointer { mapPtr in
                        var params = rmgr_ssim_Params()
                        params.width = UInt32(width)
                        params.height = UInt32(height)
                        params.imgA = rmgr_ssim_ImgParams(topLeft: ptrA.baseAddress, step: 1, stride: width)
                        params.imgB = rmgr_ssim_ImgParams(topLeft: ptrB.baseAddress, step: 1, stride: width)
                        params.ssimMap = mapPtr.baseAddress
                        params.ssimStep = 1
                        params.ssimStride = width
                        rmgr_ssim_use_default_allocator(&params)
                        return rmgr_ssim_compute_parallel(&score, &params, threadCount)
                    }
                }
            }

            guard status == 0 else {
                throw ImageComparisonError.ssimFailed(status)
            }
            guard score.isFinite else {
                throw ImageComparisonError.nonFiniteResult
            }

            firstLuminance.removeAll(keepingCapacity: false)
            secondLuminance.removeAll(keepingCapacity: false)

            if cancellation.isCancelled {
                throw ImageComparisonError.cancelled
            }

            let heatmap = try colorize(ssimMap: ssimMap, width: width, height: height, cancellation: cancellation)
            return ComparisonResult(heatmap: heatmap, ssim: Double(score))
        }
    }

    public static func writePNG(_ image: CGImage, to destinationURL: URL) throws {
        let directory = destinationURL.deletingLastPathComponent()
        let tempURL = directory.appendingPathComponent(".\(UUID().uuidString)-\(destinationURL.lastPathComponent)")

        guard let destination = CGImageDestinationCreateWithURL(
            tempURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageComparisonError.pngWriteFailed(destinationURL)
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw ImageComparisonError.pngWriteFailed(destinationURL)
        }

        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: destinationURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw ImageComparisonError.pngWriteFailed(destinationURL)
        }
    }

    private static func toLuminance(_ image: CGImage, cancellation: CancellationFlag) throws -> [UInt8] {
        try autoreleasepool {
            let width = image.width
            let height = image.height
            let bytesPerRow = width * 4
            var rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
            let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

            let rendered: Bool = rgba.withUnsafeMutableBytes { buffer in
                guard let base = buffer.baseAddress,
                      let context = CGContext(
                          data: base,
                          width: width,
                          height: height,
                          bitsPerComponent: 8,
                          bytesPerRow: bytesPerRow,
                          space: srgb,
                          bitmapInfo: bitmapInfo
                      ) else {
                    return false
                }
                context.interpolationQuality = .none
                context.setBlendMode(.copy)
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard rendered else {
                throw ImageComparisonError.bufferAllocationFailed
            }

            var luminance = [UInt8](repeating: 0, count: width * height)
            for y in 0..<height {
                if cancellation.isCancelled {
                    throw ImageComparisonError.cancelled
                }
                let rowStart = y * width
                for x in 0..<width {
                    let pixelOffset = (rowStart + x) * 4
                    let r = Int(rgba[pixelOffset])
                    let g = Int(rgba[pixelOffset + 1])
                    let b = Int(rgba[pixelOffset + 2])
                    let luma = (lumaRed * r + lumaGreen * g + lumaBlue * b + lumaRounding) >> 16
                    luminance[rowStart + x] = UInt8(clamping: luma)
                }
            }
            return luminance
        }
    }

    private static func colorize(
        ssimMap: [Float],
        width: Int,
        height: Int,
        cancellation: CancellationFlag
    ) throws -> CGImage {
        let lut = heatmapLUT
        var rgba = Data(count: width * height * 4)

        try rgba.withUnsafeMutableBytes { (rawBuffer: UnsafeMutableRawBufferPointer) in
            for y in 0..<height {
                if cancellation.isCancelled {
                    throw ImageComparisonError.cancelled
                }
                let rowStart = y * width
                for x in 0..<width {
                    let index = rowStart + x
                    let pixelSSIM = ssimMap[index]
                    guard pixelSSIM.isFinite else {
                        throw ImageComparisonError.nonFiniteResult
                    }
                    let diff = min(max(1.0 - Double(pixelSSIM), 0.0), 1.0).squareRoot()
                    let paletteIndex = min(max(Int(diff * 255.0 + 0.5), 0), 255)
                    let (r, g, b) = lut[paletteIndex]
                    let out = index * 4
                    rawBuffer[out] = r
                    rawBuffer[out + 1] = g
                    rawBuffer[out + 2] = b
                    rawBuffer[out + 3] = 255
                }
            }
        }

        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        guard let provider = CGDataProvider(data: rgba as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: srgb,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            throw ImageComparisonError.bufferAllocationFailed
        }
        return cgImage
    }
}

public final class ImageComparisonRunner {
    public struct ComparisonInput: @unchecked Sendable {
        public let fullResImage: CGImage?
        public let sourceURL: URL
        public let applyColorProfile: Bool

        public init(fullResImage: CGImage?, sourceURL: URL, applyColorProfile: Bool) {
            self.fullResImage = fullResImage
            self.sourceURL = sourceURL
            self.applyColorProfile = applyColorProfile
        }
    }

    private let queue = DispatchQueue(label: "io.github.gimletlove.imagecompare.ssim", qos: .userInitiated)
    private var currentCancellation: CancellationFlag?

    public init() {}

    deinit {
        cancel()
    }

    public func start(
        firstImage: CGImage,
        secondImage: CGImage,
        completion: @escaping (Result<ComparisonResult, Error>) -> Void
    ) {
        cancel()
        let cancellation = CancellationFlag()
        currentCancellation = cancellation

        queue.async {
            let outcome: Result<ComparisonResult, Error> = autoreleasepool {
                do {
                    let result = try ImageComparison.compare(
                        firstImage: firstImage,
                        secondImage: secondImage,
                        cancellation: cancellation
                    )
                    return .success(result)
                } catch {
                    return .failure(error)
                }
            }

            DispatchQueue.main.async {
                guard !cancellation.isCancelled else {
                    return
                }
                completion(outcome)
            }
        }
    }

    public func start(
        first: ComparisonInput,
        second: ComparisonInput,
        completion: @escaping (Result<ComparisonResult, Error>) -> Void
    ) {
        cancel()
        let cancellation = CancellationFlag()
        currentCancellation = cancellation

        queue.async {
            let outcome: Result<ComparisonResult, Error> = autoreleasepool {
                do {
                    if cancellation.isCancelled {
                        throw ImageComparisonError.cancelled
                    }
                    let firstImage = try first.fullResImage
                        ?? ImageSource.decodeImage(at: first.sourceURL, applyColorProfile: first.applyColorProfile)
                    if cancellation.isCancelled {
                        throw ImageComparisonError.cancelled
                    }
                    let secondImage = try second.fullResImage
                        ?? ImageSource.decodeImage(at: second.sourceURL, applyColorProfile: second.applyColorProfile)
                    let result = try ImageComparison.compare(
                        firstImage: firstImage,
                        secondImage: secondImage,
                        cancellation: cancellation
                    )
                    return .success(result)
                } catch {
                    return .failure(error)
                }
            }

            DispatchQueue.main.async {
                guard !cancellation.isCancelled else {
                    return
                }
                completion(outcome)
            }
        }
    }

    public func cancel() {
        currentCancellation?.cancel()
        currentCancellation = nil
    }
}
