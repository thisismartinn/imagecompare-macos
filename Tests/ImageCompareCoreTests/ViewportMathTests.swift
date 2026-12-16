import CoreGraphics
import ImageCompareCore
import XCTest

final class ViewportMathTests: XCTestCase {
    func testBestFitZoomAt1xAnd2xRetina() {
        var state = ViewportState(
            imagePixelSize: PixelSize(width: 2000, height: 1000),
            viewportPointSize: CGSize(width: 500, height: 500),
            backingScaleFactor: 1.0
        )
        XCTAssertEqual(state.bestFitZoom(), 0.25, accuracy: 1e-9)

        state.backingScaleFactor = 2.0
        XCTAssertEqual(state.bestFitZoom(), 0.5, accuracy: 1e-9)
    }

    func testZoomAtPreservesAnchorPixelUnderCursor() {
        var state = ViewportState(
            imagePixelSize: PixelSize(width: 1000, height: 1000),
            viewportPointSize: CGSize(width: 400, height: 400),
            backingScaleFactor: 2.0,
            zoomFactor: 1.0,
            imageCenter: CGPoint(x: 500, y: 500)
        )

        let cursorPoints = CGPoint(x: 120, y: 80)
        let cursorPixels = CGPoint(x: cursorPoints.x * 2.0, y: cursorPoints.y * 2.0)
        let anchorBefore = state.viewportToImagePoint(cursorPixels)

        XCTAssertTrue(state.zoomAt(viewportPoint: cursorPoints, multiplier: 2.0))
        XCTAssertEqual(state.zoomFactor, 2.0, accuracy: 1e-9)

        let anchorAfter = state.viewportToImagePoint(cursorPixels)
        XCTAssertEqual(anchorAfter.x, anchorBefore.x, accuracy: 1e-6)
        XCTAssertEqual(anchorAfter.y, anchorBefore.y, accuracy: 1e-6)
    }

    func testPanByClampsToImageBounds() {
        var state = ViewportState(
            imagePixelSize: PixelSize(width: 1000, height: 800),
            viewportPointSize: CGSize(width: 400, height: 400),
            backingScaleFactor: 1.0,
            zoomFactor: 1.0,
            imageCenter: CGPoint(x: 500, y: 400)
        )

        XCTAssertTrue(state.panBy(viewportDelta: CGPoint(x: 10000, y: 10000)))
        XCTAssertEqual(state.imageCenter.x, 200.0, accuracy: 1e-9)
        XCTAssertEqual(state.imageCenter.y, 200.0, accuracy: 1e-9)

        XCTAssertTrue(state.panBy(viewportDelta: CGPoint(x: -10000, y: -10000)))
        XCTAssertEqual(state.imageCenter.x, 800.0, accuracy: 1e-9)
        XCTAssertEqual(state.imageCenter.y, 600.0, accuracy: 1e-9)
    }

    func testFilteringThresholdAndRetinaPixelSnapping() {
        var state = ViewportState(
            imagePixelSize: PixelSize(width: 101, height: 101),
            viewportPointSize: CGSize(width: 200, height: 200),
            backingScaleFactor: 2.0,
            zoomFactor: 0.99,
            imageCenter: CGPoint(x: 50.5, y: 50.5)
        )
        XCTAssertFalse(state.usesNearestFiltering)

        state.setZoomFactor(1.0)
        XCTAssertTrue(state.usesNearestFiltering)

        let frame = state.imageFrameInViewPoints()
        // At 2x Retina, coordinates snap to 0.5pt increments (1 physical pixel).
        XCTAssertEqual(frame.origin.x * 2.0, (frame.origin.x * 2.0).rounded(), accuracy: 1e-9)
        XCTAssertEqual(frame.origin.y * 2.0, (frame.origin.y * 2.0).rounded(), accuracy: 1e-9)
        XCTAssertEqual(frame.size.width * 2.0, (frame.size.width * 2.0).rounded(), accuracy: 1e-9)
        XCTAssertEqual(frame.size.height * 2.0, (frame.size.height * 2.0).rounded(), accuracy: 1e-9)
    }
}
