import CoreGraphics
import ImageCompareCore
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class ImageComparisonTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagecompare-cmp-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeRGBAImage(
        width: Int,
        height: Int,
        colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!,
        pixel: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b, a) = pixel(x, y)
                let idx = (y * width + x) * 4
                bytes[idx] = r
                bytes[idx + 1] = g
                bytes[idx + 2] = b
                bytes[idx + 3] = a
            }
        }
        let data = Data(bytes) as CFData
        let provider = CGDataProvider(data: data)!
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    private func readRGBAPixel(_ image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        var rgba = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let srgb = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        rgba.withUnsafeMutableBytes { buf in
            let ctx = CGContext(
                data: buf.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: srgb,
                bitmapInfo: bitmapInfo
            )!
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let idx = (y * image.width + x) * 4
        return (rgba[idx], rgba[idx + 1], rgba[idx + 2], rgba[idx + 3])
    }

    func testIdenticalImagesProduceHighSSIM() throws {
        let img = makeRGBAImage(width: 64, height: 64) { x, y in
            let v = UInt8((x * 4 + y * 4) % 256)
            return (v, v, v, 255)
        }
        let result = try ImageComparison.compare(firstImage: img, secondImage: img)
        XCTAssertGreaterThan(result.ssim, 0.9999)
        XCTAssertEqual(result.heatmap.width, 64)
        XCTAssertEqual(result.heatmap.height, 64)
    }

    func testDifferentImagesProduceLowerSSIMAndColoredHeatmap() throws {
        let a = makeRGBAImage(width: 64, height: 64) { x, y in
            let v = UInt8((x * 3 + y * 2) % 128)
            return (v, v, v, 255)
        }
        let b = makeRGBAImage(width: 64, height: 64) { x, y in
            if x >= 16 && x < 48 && y >= 16 && y < 48 {
                return (255, 255, 255, 255)
            }
            let v = UInt8((x * 3 + y * 2) % 128)
            return (v, v, v, 255)
        }

        let result = try ImageComparison.compare(firstImage: a, secondImage: b)
        XCTAssertLessThan(result.ssim, 0.9)

        let center = readRGBAPixel(result.heatmap, x: 32, y: 32)
        XCTAssertGreaterThan(Int(center.0) + Int(center.1) + Int(center.2), 0)
    }

    func testDimensionMismatchThrows() {
        let a = makeRGBAImage(width: 32, height: 32) { _, _ in (0, 0, 0, 255) }
        let b = makeRGBAImage(width: 32, height: 16) { _, _ in (0, 0, 0, 255) }
        XCTAssertThrowsError(try ImageComparison.compare(firstImage: a, secondImage: b)) { error in
            XCTAssertEqual(error as? ImageComparisonError, .dimensionMismatch)
        }
    }

    func testPNGExportAndDecodeRoundTrip() throws {
        let a = makeRGBAImage(width: 32, height: 24) { x, _ in
            x < 16 ? (200, 40, 40, 255) : (40, 200, 40, 255)
        }
        let outURL = tempDir.appendingPathComponent("heatmap.png")
        try ImageComparison.writePNG(a, to: outURL)

        let probed = try ImageSource.probeImageSize(at: outURL)
        XCTAssertEqual(probed, PixelSize(width: 32, height: 24))

        let decoded = try ImageSource.decodeImage(at: outURL, applyColorProfile: true)
        XCTAssertEqual(decoded.width, 32)
        XCTAssertEqual(decoded.height, 24)
    }

    func testExifOrientationRightTransposesSizeAndRotatesPixels() throws {
        // Raw 40x20 image: (0,0)=RED, (39,0)=GREEN, (0,19)=BLUE
        let raw = makeRGBAImage(width: 40, height: 20) { x, y in
            if x < 10 && y < 10 { return (255, 0, 0, 255) }
            if x >= 30 && y < 10 { return (0, 255, 0, 255) }
            if x < 10 && y >= 10 { return (0, 0, 255, 255) }
            return (128, 128, 128, 255)
        }

        let tiffURL = tempDir.appendingPathComponent("oriented.tiff")
        guard let dest = CGImageDestinationCreateWithURL(
            tiffURL as CFURL,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else {
            return XCTFail("Failed to create TIFF destination")
        }
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
        ]
        CGImageDestinationAddImage(dest, raw, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let probed = try ImageSource.probeImageSize(at: tiffURL)
        XCTAssertEqual(probed, PixelSize(width: 20, height: 40))

        let decoded = try ImageSource.decodeImage(at: tiffURL, applyColorProfile: true)
        XCTAssertEqual(decoded.width, 20)
        XCTAssertEqual(decoded.height, 40)

        // Orientation .right (90 CW):
        // raw top-left (RED) -> visual top-right (18, 1)
        // raw top-right (GREEN) -> visual bottom-right (18, 38)
        // raw bottom-left (BLUE) -> visual top-left (1, 1)
        let topRight = readRGBAPixel(decoded, x: 18, y: 1)
        let bottomRight = readRGBAPixel(decoded, x: 18, y: 38)
        let topLeft = readRGBAPixel(decoded, x: 1, y: 1)

        XCTAssertGreaterThan(topRight.0, 220)
        XCTAssertLessThan(topRight.1, 30)

        XCTAssertGreaterThan(bottomRight.1, 220)
        XCTAssertLessThan(bottomRight.0, 30)

        XCTAssertGreaterThan(topLeft.2, 220)
        XCTAssertLessThan(topLeft.0, 30)
    }

    func testColorProfileFaithfulVsRawMode() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let img = makeRGBAImage(width: 16, height: 16, colorSpace: p3) { _, _ in
            (255, 0, 0, 255)
        }

        let url = tempDir.appendingPathComponent("p3.png")
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return XCTFail("Failed to create PNG destination")
        }
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let faithful = try ImageSource.decodeImage(at: url, applyColorProfile: true)
        XCTAssertNotEqual(faithful.colorSpace?.name, CGColorSpace.sRGB)

        let raw = try ImageSource.decodeImage(at: url, applyColorProfile: false)
        XCTAssertEqual(raw.colorSpace?.name, CGColorSpace.sRGB)
    }

    func testDecodeDisplayImageDownscalesPreservingOrientationAndColorMode() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let raw = makeRGBAImage(width: 240, height: 120, colorSpace: p3) { x, y in
            if x < 60 && y < 60 { return (255, 0, 0, 255) }
            return (20, 40, 200, 255)
        }

        let tiffURL = tempDir.appendingPathComponent("large_p3_oriented.tiff")
        guard let dest = CGImageDestinationCreateWithURL(
            tiffURL as CFURL,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else {
            return XCTFail("Failed to create TIFF destination")
        }
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
        ]
        CGImageDestinationAddImage(dest, raw, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let faithfulThumb = try ImageSource.decodeDisplayImage(at: tiffURL, maxPixelSize: 80, applyColorProfile: true)
        XCTAssertEqual(faithfulThumb.width, 40)
        XCTAssertEqual(faithfulThumb.height, 80)
        XCTAssertNotEqual(faithfulThumb.colorSpace?.name, CGColorSpace.sRGB)

        // Orientation .right puts raw top-left red block at visual top-right.
        let topRight = readRGBAPixel(faithfulThumb, x: 36, y: 4)
        XCTAssertGreaterThan(topRight.0, 200)
        XCTAssertLessThan(topRight.2, 50)

        let rawThumb = try ImageSource.decodeDisplayImage(at: tiffURL, maxPixelSize: 80, applyColorProfile: false)
        XCTAssertEqual(rawThumb.width, 40)
        XCTAssertEqual(rawThumb.height, 80)
        XCTAssertEqual(rawThumb.colorSpace?.name, CGColorSpace.sRGB)
    }

    func testMultiTileParallelSSIMOnBackgroundRunner() throws {
        let width = 513
        let height = 387
        let first = makeRGBAImage(width: width, height: height) { x, y in
            let v = UInt8((x * 3 + y * 5) % 256)
            return (v, v, v, 255)
        }
        let second = makeRGBAImage(width: width, height: height) { x, y in
            let base = (x * 3 + y * 5) % 256
            let delta = (x > 240 && x < 300 && y > 60 && y < 140) ? 45 : 0
            let v = UInt8((base + delta) % 256)
            return (v, v, v, 255)
        }

        let runner = ImageComparisonRunner()
        let expectation = expectation(description: "Multi-tile background SSIM completes")
        var captured: Result<ImageCompareCore.ComparisonResult, Error>?
        runner.start(firstImage: first, secondImage: second) { result in
            captured = result
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 15.0)

        let result = try XCTUnwrap(captured?.get())
        XCTAssertTrue(result.ssim.isFinite)
        XCTAssertGreaterThan(result.ssim, 0.0)
        XCTAssertLessThan(result.ssim, 1.0)
        XCTAssertEqual(result.heatmap.width, width)
        XCTAssertEqual(result.heatmap.height, height)
    }

    func testWorkspaceControllerBuildHeatmapEndToEnd() throws {
        let urlA = tempDir.appendingPathComponent("heat_a.png")
        let urlB = tempDir.appendingPathComponent("heat_b.png")

        let imgA = makeRGBAImage(width: 300, height: 200) { x, y in
            let v = UInt8((x * 2 + y * 3) % 256)
            return (v, v, v, 255)
        }
        let imgB = makeRGBAImage(width: 300, height: 200) { x, y in
            if x >= 80 && x < 180 && y >= 50 && y < 150 {
                return (255, 255, 255, 255)
            }
            let v = UInt8((x * 2 + y * 3) % 256)
            return (v, v, v, 255)
        }

        try ImageComparison.writePNG(imgA, to: urlA)
        try ImageComparison.writePNG(imgB, to: urlB)

        let ws = WorkspaceController(automaticallyDecodeImages: false)
        let ids = ws.importImageURLs([urlA, urlB])
        XCTAssertEqual(ids.count, 2)
        XCTAssertTrue(ws.canBuildHeatmap)

        let expectation = expectation(description: "WorkspaceController buildHeatmap completes")
        ws.onStateChanged = {
            if !ws.heatmapInProgress && ws.panes.count == 3 {
                expectation.fulfill()
            }
        }
        ws.buildHeatmap()
        XCTAssertTrue(ws.heatmapInProgress)
        wait(for: [expectation], timeout: 15.0)

        XCTAssertFalse(ws.heatmapInProgress)
        XCTAssertEqual(ws.panes.count, 3)
        let heatmapEntry = ws.panes[2].entry
        XCTAssertTrue(heatmapEntry.isHeatmap)
        XCTAssertEqual(heatmapEntry.pixelSize, PixelSize(width: 300, height: 200))
        let score = try XCTUnwrap(heatmapEntry.ssimScore)
        XCTAssertTrue(score.isFinite)
        XCTAssertLessThan(score, 0.99)
    }
}
