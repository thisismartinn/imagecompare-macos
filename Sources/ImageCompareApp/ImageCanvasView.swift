import AppKit
import ImageCompareCore
import QuartzCore

final class ImageCanvasView: NSView {
    var onActivate: (() -> Void)?
    var onPan: ((CGPoint) -> Void)?
    var onZoom: ((CGPoint, Double) -> Void)?
    var onGeometryChanged: ((CGSize, CGFloat) -> Void)?
    var contextMenuProvider: (() -> NSMenu?)?

    private let imageLayer = CALayer()
    private var currentImage: CGImage?
    private var viewportState = ViewportState()
    private var isFullResolution = true
    private var isDragging = false
    private var lastDragPoint: CGPoint = .zero
    private var lastReportedSize: CGSize = .zero
    private var lastReportedScale: CGFloat = 0.0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayer()
    }

    private func setupLayer() {
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true

        // Child layer keeps isGeometryFlipped == false so CGImage draws right-side-up inside our flipped NSView.
        imageLayer.isGeometryFlipped = false
        imageLayer.contentsGravity = .resize
        imageLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(imageLayer)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func update(image: CGImage?, viewport: ViewportState, isFullResolution: Bool) {
        let imageChanged = (currentImage !== image)
        currentImage = image
        viewportState = viewport
        self.isFullResolution = isFullResolution
        applyLayerState(imageChanged: imageChanged)
    }

    func updateViewport(_ viewport: ViewportState, isFullResolution: Bool) {
        viewportState = viewport
        self.isFullResolution = isFullResolution
        applyLayerState(imageChanged: false)
    }

    func releaseGPUContents() {
        guard currentImage != nil || imageLayer.contents != nil else {
            return
        }
        currentImage = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        imageLayer.isHidden = true
        imageLayer.frame = .zero
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        reportGeometryIfChanged()
        applyLayerState(imageChanged: false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        reportGeometryIfChanged()
        applyLayerState(imageChanged: false)
    }

    private func reportGeometryIfChanged() {
        let scale = window?.backingScaleFactor ?? viewportState.effectiveScale
        guard bounds.size != lastReportedSize || scale != lastReportedScale else {
            return
        }
        lastReportedSize = bounds.size
        lastReportedScale = scale
        onGeometryChanged?(bounds.size, scale)
    }

    override func mouseDown(with event: NSEvent) {
        guard event.buttonNumber == 0 else {
            super.mouseDown(with: event)
            return
        }
        if event.modifierFlags.contains(.command), let window {
            window.performDrag(with: event)
            return
        }
        onActivate?()
        isDragging = true
        lastDragPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else {
            super.mouseDragged(with: event)
            return
        }
        let current = convert(event.locationInWindow, from: nil)
        let delta = CGPoint(x: current.x - lastDragPoint.x, y: current.y - lastDragPoint.y)
        lastDragPoint = current
        onPan?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        if event.buttonNumber == 0 {
            isDragging = false
            return
        }
        super.mouseUp(with: event)
    }

    override func magnify(with event: NSEvent) {
        onActivate?()
        let localPoint = convert(event.locationInWindow, from: nil)
        let multiplier = max(0.1, 1.0 + Double(event.magnification))
        onZoom?(localPoint, multiplier)
    }

    override func scrollWheel(with event: NSEvent) {
        onActivate?()
        let localPoint = convert(event.locationInWindow, from: nil)

        if event.hasPreciseScrollingDeltas {
            let modifiers = event.modifierFlags.intersection([.option, .command])
            if !modifiers.isEmpty {
                let dy = Double(event.scrollingDeltaY)
                guard dy != 0.0 else { return }
                onZoom?(localPoint, pow(1.01, dy))
            } else {
                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                guard dx != 0.0 || dy != 0.0 else { return }
                onPan?(CGPoint(x: dx, y: dy))
            }
            return
        }

        let deltaY = Double(event.scrollingDeltaY)
        guard deltaY != 0.0 else { return }
        let clampedUnits = min(max(deltaY, -8.0), 8.0)
        onZoom?(localPoint, pow(1.2, clampedUnits))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onActivate?()
        return contextMenuProvider?()
    }

    private func applyLayerState(imageChanged: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let scale = window?.backingScaleFactor ?? viewportState.effectiveScale
        if imageChanged {
            imageLayer.contents = currentImage
        }
        imageLayer.contentsScale = scale

        if currentImage == nil {
            imageLayer.isHidden = true
            imageLayer.frame = .zero
            return
        }

        imageLayer.isHidden = false
        let useNearest = viewportState.usesNearestFiltering && isFullResolution
        imageLayer.magnificationFilter = useNearest ? .nearest : .linear
        imageLayer.minificationFilter = useNearest ? .nearest : .trilinear
        imageLayer.frame = viewportState.imageFrameInViewPoints()
    }
}
