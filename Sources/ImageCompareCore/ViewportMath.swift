import CoreGraphics
import Foundation

public struct ViewportState: Equatable, Sendable {
    public static let minZoomFactor: Double = 0.01
    public static let maxZoomFactor: Double = 50.0  // 5000%

    public var imagePixelSize: PixelSize
    public var viewportPointSize: CGSize
    public var backingScaleFactor: CGFloat
    public var zoomFactor: Double
    public var imageCenter: CGPoint

    public init(
        imagePixelSize: PixelSize = .zero,
        viewportPointSize: CGSize = .zero,
        backingScaleFactor: CGFloat = 1.0,
        zoomFactor: Double = 1.0,
        imageCenter: CGPoint = .zero
    ) {
        self.imagePixelSize = imagePixelSize
        self.viewportPointSize = viewportPointSize
        self.backingScaleFactor = max(1.0, backingScaleFactor)
        self.zoomFactor = min(max(zoomFactor, Self.minZoomFactor), Self.maxZoomFactor)
        self.imageCenter = imageCenter
    }

    public var effectiveScale: CGFloat {
        max(1.0, backingScaleFactor)
    }

    public var viewportPixelSize: CGSize {
        CGSize(
            width: max(0.0, viewportPointSize.width) * effectiveScale,
            height: max(0.0, viewportPointSize.height) * effectiveScale
        )
    }

    public var viewportCenterPixels: CGPoint {
        let size = viewportPixelSize
        return CGPoint(x: size.width / 2.0, y: size.height / 2.0)
    }

    public var usesNearestFiltering: Bool {
        zoomFactor >= 1.0
    }

    public func viewportToImagePoint(_ viewportPixelPoint: CGPoint) -> CGPoint {
        let centerPx = viewportCenterPixels
        return CGPoint(
            x: imageCenter.x + (viewportPixelPoint.x - centerPx.x) / zoomFactor,
            y: imageCenter.y + (viewportPixelPoint.y - centerPx.y) / zoomFactor
        )
    }

    public func bestFitZoom() -> Double {
        let vp = viewportPixelSize
        guard vp.width > 0.0, vp.height > 0.0, !imagePixelSize.isEmpty else {
            return 1.0
        }
        let fit = min(
            Double(vp.width) / Double(imagePixelSize.width),
            Double(vp.height) / Double(imagePixelSize.height)
        )
        return Self.clampZoom(fit)
    }

    public func clampedCenter(_ point: CGPoint) -> CGPoint {
        guard !imagePixelSize.isEmpty else {
            return point
        }
        let vpCenter = viewportCenterPixels
        let halfVisibleX = Double(vpCenter.x) / zoomFactor
        let halfVisibleY = Double(vpCenter.y) / zoomFactor
        let imgW = Double(imagePixelSize.width)
        let imgH = Double(imagePixelSize.height)

        let minX = min(halfVisibleX, imgW / 2.0)
        let minY = min(halfVisibleY, imgH / 2.0)
        let maxX = max(minX, imgW - halfVisibleX)
        let maxY = max(minY, imgH - halfVisibleY)

        return CGPoint(
            x: min(max(Double(point.x), minX), maxX),
            y: min(max(Double(point.y), minY), maxY)
        )
    }

    @discardableResult
    public mutating func setZoomFactor(_ value: Double) -> Bool {
        let previous = zoomFactor
        let previousCenter = imageCenter
        if value.isFinite {
            zoomFactor = Self.clampZoom(value)
        }
        imageCenter = clampedCenter(imageCenter)
        return !Self.fuzzyEqual(previous, zoomFactor) || imageCenter != previousCenter
    }

    @discardableResult
    public mutating func setImageCenter(_ center: CGPoint) -> Bool {
        let previous = imageCenter
        imageCenter = clampedCenter(center)
        return imageCenter != previous
    }

    @discardableResult
    public mutating func setBestFit() -> Bool {
        let previousZoom = zoomFactor
        let previousCenter = imageCenter
        zoomFactor = bestFitZoom()
        if !imagePixelSize.isEmpty {
            imageCenter = clampedCenter(
                CGPoint(
                    x: Double(imagePixelSize.width) / 2.0,
                    y: Double(imagePixelSize.height) / 2.0
                )
            )
        }
        return !Self.fuzzyEqual(previousZoom, zoomFactor) || imageCenter != previousCenter
    }

    @discardableResult
    public mutating func zoomAt(viewportPoint: CGPoint, multiplier: Double) -> Bool {
        guard multiplier.isFinite, multiplier > 0.0 else {
            return false
        }
        let previousZoom = zoomFactor
        let previousCenter = imageCenter

        let scale = Double(effectiveScale)
        let viewportPixels = CGPoint(x: Double(viewportPoint.x) * scale, y: Double(viewportPoint.y) * scale)
        let anchor = viewportToImagePoint(viewportPixels)

        zoomFactor = Self.clampZoom(previousZoom * multiplier)
        let centerPx = viewportCenterPixels
        let newCenter = CGPoint(
            x: Double(anchor.x) - (Double(viewportPixels.x) - Double(centerPx.x)) / zoomFactor,
            y: Double(anchor.y) - (Double(viewportPixels.y) - Double(centerPx.y)) / zoomFactor
        )
        imageCenter = clampedCenter(newCenter)

        return !Self.fuzzyEqual(previousZoom, zoomFactor) || imageCenter != previousCenter
    }

    @discardableResult
    public mutating func panBy(viewportDelta: CGPoint) -> Bool {
        let previousCenter = imageCenter
        let scale = Double(effectiveScale)
        let nextCenter = CGPoint(
            x: Double(imageCenter.x) - Double(viewportDelta.x) * scale / zoomFactor,
            y: Double(imageCenter.y) - Double(viewportDelta.y) * scale / zoomFactor
        )
        imageCenter = clampedCenter(nextCenter)
        return imageCenter != previousCenter
    }

    public mutating func resetForImageSize(_ size: PixelSize) {
        imagePixelSize = size
        if size.isEmpty {
            imageCenter = .zero
        } else {
            imageCenter = clampedCenter(
                CGPoint(x: Double(size.width) / 2.0, y: Double(size.height) / 2.0)
            )
        }
    }

    public mutating func updateViewportGeometry(pointSize: CGSize, backingScaleFactor: CGFloat) {
        self.viewportPointSize = pointSize
        self.backingScaleFactor = max(1.0, backingScaleFactor)
        imageCenter = clampedCenter(imageCenter)
        if imageCenter == .zero && !imagePixelSize.isEmpty {
            imageCenter = clampedCenter(
                CGPoint(x: Double(imagePixelSize.width) / 2.0, y: Double(imagePixelSize.height) / 2.0)
            )
        }
    }

    public func imageFrameInViewPoints() -> CGRect {
        guard !imagePixelSize.isEmpty, viewportPointSize.width > 0, viewportPointSize.height > 0 else {
            return .zero
        }
        let topLeft = viewportToImagePoint(.zero)
        let scalePx = Double(effectiveScale)
        let pointScale = zoomFactor / scalePx

        func snap(_ points: Double) -> CGFloat {
            CGFloat((points * scalePx).rounded() / scalePx)
        }

        return CGRect(
            x: snap(-Double(topLeft.x) * pointScale),
            y: snap(-Double(topLeft.y) * pointScale),
            width: snap(Double(imagePixelSize.width) * pointScale),
            height: snap(Double(imagePixelSize.height) * pointScale)
        )
    }

    public static func clampZoom(_ value: Double) -> Double {
        guard value.isFinite else {
            return 1.0
        }
        return min(max(value, minZoomFactor), maxZoomFactor)
    }

    public static func fuzzyEqual(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= 1e-9 * max(1.0, max(abs(a), abs(b)))
    }
}
