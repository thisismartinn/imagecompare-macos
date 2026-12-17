import CoreGraphics
import ImageCompareCore
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class WorkspaceControllerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagecompare-ws-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func writeTestPNG(name: String, width: Int, height: Int) throws -> URL {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgb,
            bitmapInfo: bitmapInfo
        )!
        ctx.setFillColor(CGColor(colorSpace: srgb, components: [0.3, 0.6, 0.9, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = ctx.makeImage()!
        let url = tempDir.appendingPathComponent(name)
        try ImageComparison.writePNG(img, to: url)
        return url
    }

    func testMaxEntriesAndDeduplication() throws {
        var urls: [URL] = []
        for i in 0..<15 {
            urls.append(try writeTestPNG(name: "img_\(i).png", width: 20, height: 20))
        }

        let ws = WorkspaceController(automaticallyDecodeImages: false)
        // Import duplicate of first entry alongside all 15 unique files.
        let added = ws.importImageURLs([urls[0]] + urls)
        XCTAssertEqual(added.count, WorkspaceController.maxEntries)
        XCTAssertEqual(ws.panes.count, WorkspaceController.maxEntries)
    }

    func testGridDimensionsMatchUpstreamRules() throws {
        let ws = WorkspaceController(automaticallyDecodeImages: false)
        XCTAssertEqual(ws.gridDimensions().columns, 1)
        XCTAssertEqual(ws.gridDimensions().rows, 1)

        var urls: [URL] = []
        for i in 0..<12 {
            urls.append(try writeTestPNG(name: "g_\(i).png", width: 16, height: 16))
        }

        func assertGrid(_ count: Int, cols: Int, rows: Int) {
            let wsCase = WorkspaceController(automaticallyDecodeImages: false)
            wsCase.importImageURLs(Array(urls.prefix(count)))
            let dims = wsCase.gridDimensions()
            XCTAssertEqual(dims.columns, cols, "count=\(count)")
            XCTAssertEqual(dims.rows, rows, "count=\(count)")
        }

        assertGrid(1, cols: 1, rows: 1)
        assertGrid(2, cols: 2, rows: 1)
        assertGrid(3, cols: 3, rows: 1)
        assertGrid(4, cols: 2, rows: 2)
        assertGrid(5, cols: 3, rows: 2)
        assertGrid(6, cols: 3, rows: 2)
        assertGrid(9, cols: 3, rows: 3)
        assertGrid(12, cols: 4, rows: 3)
    }

    func testRelativeSyncAcrossDifferentResolutionsAndLockRejoin() throws {
        let lowRes = try writeTestPNG(name: "low.png", width: 100, height: 100)
        let highRes = try writeTestPNG(name: "high.png", width: 200, height: 200)

        let ws = WorkspaceController(automaticallyDecodeImages: false)
        let ids = ws.importImageURLs([lowRes, highRes])
        XCTAssertEqual(ids.count, 2)
        XCTAssertTrue(ws.canMatchZoomAction)
        XCTAssertTrue(ws.matchZoomEnabled)

        for id in ids {
            ws.updateViewportGeometry(paneID: id, pointSize: CGSize(width: 400, height: 400), backingScaleFactor: 1.0)
        }

        // At 400x400 viewport: low (100x100) bestFit = 4.0; high (200x200) bestFit = 2.0.
        XCTAssertEqual(ws.panes[0].viewport.zoomFactor, 4.0, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 2.0, accuracy: 1e-6)

        // Zoom lowRes by 2x around center -> lowRes zoom = 8.0, highRes relative zoom = 4.0.
        ws.handleUserZoom(paneID: ids[0], viewportPoint: CGPoint(x: 200, y: 200), multiplier: 2.0)
        XCTAssertEqual(ws.panes[0].viewport.zoomFactor, 8.0, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 4.0, accuracy: 1e-6)

        // Switch to absolute sync -> highRes matches lowRes absolute zoom (8.0).
        ws.toggleMatchZoom()
        XCTAssertFalse(ws.matchZoomEnabled)
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 8.0, accuracy: 1e-6)

        // Lock highRes and zoom it independently; lowRes should remain at 8.0.
        ws.toggleLock(entryID: ids[1])
        ws.handleUserZoom(paneID: ids[1], viewportPoint: CGPoint(x: 200, y: 200), multiplier: 0.5)
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 4.0, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[0].viewport.zoomFactor, 8.0, accuracy: 1e-6)

        // Unlock highRes -> rejoins lowRes at 8.0 (absolute mode).
        ws.toggleLock(entryID: ids[1])
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 8.0, accuracy: 1e-6)
    }

    func testStackModeCyclingAndAutoExitAndFocus() throws {
        let a = try writeTestPNG(name: "a.png", width: 32, height: 32)
        let b = try writeTestPNG(name: "b.png", width: 32, height: 32)
        let c = try writeTestPNG(name: "c.png", width: 32, height: 32)

        let ws = WorkspaceController(automaticallyDecodeImages: false)
        let ids = ws.importImageURLs([a, b, c])
        XCTAssertEqual(ws.activeEntryID, ids[0])

        ws.toggleOverlayMode()
        XCTAssertTrue(ws.overlayModeEnabled)
        XCTAssertEqual(ws.layoutPaneCount, 1)
        XCTAssertTrue(ws.isPaneVisible(ids[0]))
        XCTAssertFalse(ws.isPaneVisible(ids[1]))

        ws.stepImage(step: 1)
        XCTAssertEqual(ws.activeEntryID, ids[1])
        XCTAssertTrue(ws.isPaneVisible(ids[1]))

        // Move is blocked in overlay mode.
        XCTAssertFalse(ws.moveActiveEntry(direction: -1))

        // Focus disables stepping, Escape clears focus.
        ws.toggleFocusActivePane()
        XCTAssertEqual(ws.focusedEntryID, ids[1])
        ws.stepImage(step: 1)
        XCTAssertEqual(ws.activeEntryID, ids[1])
        ws.clearFocus()
        XCTAssertNil(ws.focusedEntryID)

        // Remove entries until <= 1 source remains -> overlay auto-exits.
        XCTAssertTrue(ws.removeEntry(id: ids[2]))
        XCTAssertTrue(ws.overlayModeEnabled)
        XCTAssertTrue(ws.removeEntry(id: ids[1]))
        XCTAssertFalse(ws.overlayModeEnabled)
    }

    func testChromeHiddenToggle() {
        let ws = WorkspaceController(automaticallyDecodeImages: false)
        var stateChanges = 0
        ws.onStateChanged = { stateChanges += 1 }

        XCTAssertFalse(ws.chromeHidden)
        ws.toggleChromeHidden()
        XCTAssertTrue(ws.chromeHidden)
        XCTAssertEqual(stateChanges, 1)

        ws.setChromeHidden(true)
        XCTAssertEqual(stateChanges, 1)

        ws.toggleChromeHidden()
        XCTAssertFalse(ws.chromeHidden)
        XCTAssertEqual(stateChanges, 2)
    }

    func testTargetDecodeMaxPixelsBuckets() {
        let size = PixelSize(width: 4096, height: 3072)
        XCTAssertEqual(
            WorkspaceController.targetDecodeMaxPixels(for: size, zoomFactor: 0.2, isVisible: true),
            1024
        )
        XCTAssertEqual(
            WorkspaceController.targetDecodeMaxPixels(for: size, zoomFactor: 0.45, isVisible: true),
            2048
        )
        XCTAssertEqual(
            WorkspaceController.targetDecodeMaxPixels(for: size, zoomFactor: 0.8, isVisible: true),
            4096
        )
        XCTAssertEqual(
            WorkspaceController.targetDecodeMaxPixels(for: size, zoomFactor: 2.0, isVisible: false),
            1024
        )
    }

    func testLRUFullResEvictionRetainsPreview() throws {
        let urlA = try writeTestPNG(name: "lru_a.png", width: 2048, height: 1024)
        let urlB = try writeTestPNG(name: "lru_b.png", width: 2048, height: 1024)
        let fullA = try ImageSource.decodeImage(at: urlA, applyColorProfile: true)
        let fullB = try ImageSource.decodeImage(at: urlB, applyColorProfile: true)

        // Budget holds only one 2048x1024 full-res image (~8 MB), forcing eviction of inactive pane.
        let singleFullBytes = fullA.bytesPerRow * fullA.height
        let ws = WorkspaceController(
            automaticallyDecodeImages: false,
            maxFullResMemoryBytes: singleFullBytes + 1024
        )

        let ids = ws.importImageURLs([urlA, urlB])
        XCTAssertEqual(ids.count, 2)

        ws.activateEntry(id: ids[1])
        ws.setDecodedImage(fullA, for: ids[0], generation: 1, requestedMaxPixels: 2048)
        XCTAssertNotNil(ws.pane(for: ids[0])?.entry.fullResImage)

        ws.setDecodedImage(fullB, for: ids[1], generation: 1, requestedMaxPixels: 2048)

        // Pane 0 should have its fullResImage evicted while keeping a lightweight previewImage.
        XCTAssertNil(ws.pane(for: ids[0])?.entry.fullResImage)
        XCTAssertNotNil(ws.pane(for: ids[0])?.entry.previewImage)
        XCTAssertNotNil(ws.pane(for: ids[0])?.entry.image)
        XCTAssertNotNil(ws.pane(for: ids[1])?.entry.fullResImage)
    }

    func testFastPathOnViewportsChangedSkipsFullStateReloadOnPanAndZoom() throws {
        let url = try writeTestPNG(name: "pan.png", width: 1000, height: 1000)
        let ws = WorkspaceController(automaticallyDecodeImages: false)
        let ids = ws.importImageURLs([url])
        ws.updateViewportGeometry(paneID: ids[0], pointSize: CGSize(width: 400, height: 400), backingScaleFactor: 1.0)

        var stateChanges = 0
        var viewportChanges = 0
        ws.onStateChanged = { stateChanges += 1 }
        ws.onViewportsChanged = { viewportChanges += 1 }

        ws.handleUserZoom(paneID: ids[0], viewportPoint: CGPoint(x: 200, y: 200), multiplier: 2.0)
        ws.handleUserPan(paneID: ids[0], viewportDelta: CGPoint(x: 20, y: 15))

        XCTAssertEqual(stateChanges, 0)
        XCTAssertEqual(viewportChanges, 2)
    }

    func testGridAndSideBySideLayoutModes() throws {
        let a = try writeTestPNG(name: "grid_a.png", width: 32, height: 32)
        let b = try writeTestPNG(name: "grid_b.png", width: 32, height: 32)
        let c = try writeTestPNG(name: "grid_c.png", width: 32, height: 32)
        let d = try writeTestPNG(name: "grid_d.png", width: 32, height: 32)

        let ws2 = WorkspaceController(automaticallyDecodeImages: false)
        ws2.importImageURLs([a, b])
        XCTAssertEqual(ws2.layoutMode, .sideBySide)
        XCTAssertEqual(ws2.gridDimensions().columns, 2)
        XCTAssertEqual(ws2.gridDimensions().rows, 1)

        ws2.toggleGridMode()
        XCTAssertEqual(ws2.layoutMode, .grid)
        XCTAssertEqual(ws2.gridDimensions().columns, 1)
        XCTAssertEqual(ws2.gridDimensions().rows, 2)

        ws2.toggleGridMode()
        XCTAssertEqual(ws2.layoutMode, .sideBySide)
        XCTAssertEqual(ws2.gridDimensions().columns, 2)
        XCTAssertEqual(ws2.gridDimensions().rows, 1)

        let ws3 = WorkspaceController(automaticallyDecodeImages: false)
        ws3.importImageURLs([a, b, c])
        XCTAssertEqual(ws3.layoutMode, .sideBySide)
        XCTAssertEqual(ws3.gridDimensions().columns, 3)
        XCTAssertEqual(ws3.gridDimensions().rows, 1)

        ws3.toggleGridMode()
        XCTAssertEqual(ws3.layoutMode, .grid)
        XCTAssertEqual(ws3.gridDimensions().columns, 2)
        XCTAssertEqual(ws3.gridDimensions().rows, 2)

        let ws4 = WorkspaceController(automaticallyDecodeImages: false)
        ws4.importImageURLs([a, b, c, d])
        XCTAssertEqual(ws4.layoutMode, .grid)
        XCTAssertEqual(ws4.gridDimensions().columns, 2)
        XCTAssertEqual(ws4.gridDimensions().rows, 2)

        ws4.toggleGridMode()
        XCTAssertEqual(ws4.layoutMode, .sideBySide)
        XCTAssertEqual(ws4.gridDimensions().columns, 4)
        XCTAssertEqual(ws4.gridDimensions().rows, 1)

        ws4.toggleGridMode()
        XCTAssertEqual(ws4.layoutMode, .grid)
        ws4.toggleOverlayMode()
        XCTAssertEqual(ws4.layoutMode, .stacked)
        ws4.toggleOverlayMode()
        XCTAssertEqual(ws4.layoutMode, .grid)
    }

    func testGlobalSyncToggleIndependentPanZoomAndAlignedResync() throws {
        let imgA = try writeTestPNG(name: "sync_a.png", width: 1000, height: 1000)
        let imgB = try writeTestPNG(name: "sync_b.png", width: 1000, height: 1000)

        let ws = WorkspaceController(automaticallyDecodeImages: false)
        let ids = ws.importImageURLs([imgA, imgB])
        XCTAssertEqual(ids.count, 2)
        XCTAssertTrue(ws.syncEnabled)
        XCTAssertTrue(ws.matchZoomEnabled)

        for id in ids {
            ws.updateViewportGeometry(paneID: id, pointSize: CGSize(width: 400, height: 400), backingScaleFactor: 1.0)
        }

        // Disable global pan/zoom sync -> each pane pans and zooms independently.
        ws.toggleSyncEnabled()
        XCTAssertFalse(ws.syncEnabled)

        ws.handleUserZoom(paneID: ids[0], viewportPoint: CGPoint(x: 200, y: 200), multiplier: 2.5)
        ws.handleUserPan(paneID: ids[0], viewportDelta: CGPoint(x: 40, y: 20))
        XCTAssertEqual(ws.panes[0].viewport.zoomFactor, 1.0, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 0.4, accuracy: 1e-6)

        let center0AfterOffPan = ws.panes[0].viewport.imageCenter
        let center1BeforeOffPan = ws.panes[1].viewport.imageCenter
        XCTAssertNotEqual(center0AfterOffPan, CGPoint(x: 500, y: 500))
        XCTAssertEqual(center1BeforeOffPan, CGPoint(x: 500, y: 500))

        ws.handleUserZoom(paneID: ids[1], viewportPoint: CGPoint(x: 200, y: 200), multiplier: 2.5)
        ws.handleUserPan(paneID: ids[1], viewportDelta: CGPoint(x: -30, y: -10))
        XCTAssertEqual(ws.panes[0].viewport.imageCenter, center0AfterOffPan)
        let center1AfterOffPan = ws.panes[1].viewport.imageCenter
        XCTAssertNotEqual(center1AfterOffPan, center1BeforeOffPan)

        // Re-enable sync -> preserves aligned per-photo offsets and moves both panes in lockstep.
        ws.toggleSyncEnabled()
        XCTAssertTrue(ws.syncEnabled)
        XCTAssertEqual(ws.panes[0].viewport.imageCenter.x, center0AfterOffPan.x, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.imageCenter.x, center1AfterOffPan.x, accuracy: 1e-6)

        ws.handleUserPan(paneID: ids[0], viewportDelta: CGPoint(x: 25, y: 0))
        XCTAssertEqual(ws.panes[0].viewport.imageCenter.x, center0AfterOffPan.x - 25.0, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.imageCenter.x, center1AfterOffPan.x - 25.0, accuracy: 1e-6)

        ws.handleUserZoom(paneID: ids[0], viewportPoint: CGPoint(x: 200, y: 200), multiplier: 2.0)
        XCTAssertEqual(ws.panes[0].viewport.zoomFactor, 2.0, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 2.0, accuracy: 1e-6)

        // Best Fit resets both unlocked panes to centered Best Fit.
        ws.setBestFit(from: ids[0])
        XCTAssertEqual(ws.panes[0].viewport.zoomFactor, 0.4, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.zoomFactor, 0.4, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[0].viewport.imageCenter.x, 500.0, accuracy: 1e-6)
        XCTAssertEqual(ws.panes[1].viewport.imageCenter.x, 500.0, accuracy: 1e-6)
    }
}
