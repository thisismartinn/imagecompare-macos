import AppKit
import ImageCompareCore

struct ComparisonPaneActions {
    let onActivate: (UUID) -> Void
    let onRemove: (UUID) -> Void
    let onCopyPath: (URL) -> Void
    let onRevealInFinder: (URL) -> Void
    let onMove: (UUID, Int) -> Void
    let onExportHeatmap: (UUID) -> Void
    let onToggleFocus: (UUID) -> Void
    let onToggleLock: (UUID) -> Void
    let onZoom: (UUID, CGPoint, Double) -> Void
    let onPan: (UUID, CGPoint) -> Void
    let onGeometryChanged: (UUID, CGSize, CGFloat) -> Void
}

private final class TranslucentHUDView: NSVisualEffectView {
    private var restingAlpha: CGFloat = 0.58
    private var hoverAlpha: CGFloat = 0.96
    private var trackingArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    convenience init(restingAlpha: CGFloat, hoverAlpha: CGFloat, cornerRadius: CGFloat) {
        self.init(frame: .zero)
        self.restingAlpha = restingAlpha
        self.hoverAlpha = hoverAlpha
        material = .hudWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        alphaValue = restingAlpha
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        animator().alphaValue = hoverAlpha
    }

    override func mouseExited(with event: NSEvent) {
        animator().alphaValue = restingAlpha
    }
}

final class ComparisonPaneView: NSView {
    struct DisplayModel {
        struct StackItem {
            let id: UUID
            let title: String
            let isCurrent: Bool
        }

        let pane: PaneState
        let isActive: Bool
        let isFocused: Bool
        let canMove: Bool
        let chromeHidden: Bool
        let stackItems: [StackItem]?
    }

    let entryID: UUID
    private let actions: ComparisonPaneActions

    private let headerContainer = NSView()
    private let focusBadge = NSTextField(labelWithString: "[F]")
    private let lockBadge = NSTextField(labelWithString: "[L]")
    private let titleLabel = NSTextField(labelWithString: "")
    private let stackTabsView = NSStackView()
    private let stackDetailsLabel = NSTextField(labelWithString: "")
    private let closeButton = NonFocusingButton()
    private let activeLineView = NSView()
    private let canvasView = ImageCanvasView()

    private let minimalCloseContainer = TranslucentHUDView(restingAlpha: 0.55, hoverAlpha: 0.96, cornerRadius: 12)
    private let minimalCloseButton = NonFocusingButton()
    private let minimalBadgeContainer = TranslucentHUDView(restingAlpha: 0.65, hoverAlpha: 0.9, cornerRadius: 8)
    private let minimalBadgeLabel = NSTextField(labelWithString: "")

    private var currentModel: DisplayModel?
    private var stackButtons: [NonFocusingButton] = []
    private var stackButtonIDs: [UUID] = []

    private static let headerHeight: CGFloat = 26.0
    private static let canvasTopOffset: CGFloat = 30.0
    private static let stackDetailsReservedWidth: CGFloat = {
        let sample = "00000x00000 • 000.00 MB" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]
        return ceil(sample.size(withAttributes: attrs).width) + 4.0
    }()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    init(entryID: UUID, actions: ComparisonPaneActions) {
        self.entryID = entryID
        self.actions = actions
        super.init(frame: .zero)
        setupSubviews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupSubviews() {
        wantsLayer = true
        layer?.masksToBounds = true

        headerContainer.wantsLayer = true
        addSubview(headerContainer)

        focusBadge.font = .boldSystemFont(ofSize: 11)
        focusBadge.textColor = .systemOrange
        focusBadge.toolTip = "Focused view (Enter to exit)"
        focusBadge.setAccessibilityLabel("Focused view")
        headerContainer.addSubview(focusBadge)

        lockBadge.font = .boldSystemFont(ofSize: 11)
        lockBadge.textColor = .systemOrange
        lockBadge.toolTip = "Synchronization locked"
        lockBadge.setAccessibilityLabel("Synchronization locked")
        headerContainer.addSubview(lockBadge)

        titleLabel.font = .systemFont(ofSize: 12)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true
        headerContainer.addSubview(titleLabel)

        stackTabsView.orientation = .horizontal
        stackTabsView.alignment = .centerY
        stackTabsView.distribution = .fillEqually
        stackTabsView.spacing = 4
        headerContainer.addSubview(stackTabsView)

        stackDetailsLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        stackDetailsLabel.textColor = .secondaryLabelColor
        stackDetailsLabel.alignment = .right
        stackDetailsLabel.lineBreakMode = .byTruncatingHead
        stackDetailsLabel.maximumNumberOfLines = 1
        headerContainer.addSubview(stackDetailsLabel)

        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Remove image")
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "Remove image"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        headerContainer.addSubview(closeButton)

        activeLineView.wantsLayer = true
        activeLineView.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        addSubview(activeLineView)

        canvasView.onActivate = { [weak self] in
            guard let self else { return }
            self.actions.onActivate(self.entryID)
        }
        canvasView.onPan = { [weak self] delta in
            guard let self else { return }
            self.actions.onPan(self.entryID, delta)
        }
        canvasView.onZoom = { [weak self] point, multiplier in
            guard let self else { return }
            self.actions.onZoom(self.entryID, point, multiplier)
        }
        canvasView.onGeometryChanged = { [weak self] pointSize, scale in
            guard let self else { return }
            self.actions.onGeometryChanged(self.entryID, pointSize, scale)
        }
        canvasView.contextMenuProvider = { [weak self] in
            self?.buildContextMenu()
        }
        addSubview(canvasView)

        // Floating minimal chrome controls
        minimalCloseButton.isBordered = false
        minimalCloseButton.bezelStyle = .regularSquare
        let closeConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        minimalCloseButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close image")?
            .withSymbolConfiguration(closeConfig)
        minimalCloseButton.imagePosition = .imageOnly
        minimalCloseButton.contentTintColor = .white
        minimalCloseButton.toolTip = "Close image"
        minimalCloseButton.target = self
        minimalCloseButton.action = #selector(closeClicked)
        minimalCloseContainer.addSubview(minimalCloseButton)
        addSubview(minimalCloseContainer)

        minimalBadgeLabel.font = .boldSystemFont(ofSize: 11)
        minimalBadgeLabel.textColor = .systemOrange
        minimalBadgeContainer.addSubview(minimalBadgeLabel)
        addSubview(minimalBadgeContainer)
    }

    func update(with model: DisplayModel) {
        currentModel = model

        if model.chromeHidden {
            headerContainer.isHidden = true
            activeLineView.isHidden = true
            minimalCloseContainer.isHidden = false

            var badges: [String] = []
            if model.isFocused { badges.append("[F]") }
            if model.pane.isSynchronizationLocked { badges.append("[L]") }
            minimalBadgeContainer.isHidden = badges.isEmpty
            minimalBadgeLabel.stringValue = badges.joined(separator: " ")
        } else {
            headerContainer.isHidden = false
            minimalCloseContainer.isHidden = true
            minimalBadgeContainer.isHidden = true

            focusBadge.isHidden = !model.isFocused
            lockBadge.isHidden = !model.pane.isSynchronizationLocked
            activeLineView.isHidden = !model.isActive
            activeLineView.layer?.backgroundColor = NSColor.controlAccentColor.cgColor

            let subtitle = model.pane.entry.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let fullTitle = subtitle.isEmpty ? model.pane.entry.title : "\(model.pane.entry.title) • \(subtitle)"

            if let stackItems = model.stackItems {
                titleLabel.isHidden = true
                stackTabsView.isHidden = false
                stackDetailsLabel.isHidden = false
                stackDetailsLabel.stringValue = model.pane.entry.subtitle
                stackDetailsLabel.toolTip = model.pane.entry.subtitle
                rebuildStackTabs(stackItems)
            } else {
                titleLabel.isHidden = false
                stackTabsView.isHidden = true
                stackDetailsLabel.isHidden = true
                titleLabel.stringValue = fullTitle
                titleLabel.toolTip = fullTitle
            }
        }

        canvasView.update(
            image: model.pane.entry.image,
            viewport: model.pane.viewport,
            isFullResolution: model.pane.entry.isFullResolutionLoaded
        )
        needsLayout = true
    }

    func updateViewport(_ viewport: ViewportState, isFullResolution: Bool) {
        canvasView.updateViewport(viewport, isFullResolution: isFullResolution)
    }

    func releaseGPUContents() {
        canvasView.releaseGPUContents()
    }

    private func rebuildStackTabs(_ items: [DisplayModel.StackItem]) {
        if stackButtons.count != items.count {
            for view in stackTabsView.arrangedSubviews {
                stackTabsView.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            stackButtons.removeAll()
            stackButtonIDs.removeAll()

            for index in items.indices {
                let button = NonFocusingButton(title: "", target: self, action: #selector(stackTabClicked(_:)))
                button.tag = index
                button.isBordered = false
                button.wantsLayer = true
                button.layer?.cornerRadius = 4
                button.font = .systemFont(ofSize: 12)
                button.lineBreakMode = .byTruncatingMiddle
                button.alignment = .left
                stackTabsView.addArrangedSubview(button)
                stackButtons.append(button)
            }
        }

        stackButtonIDs = items.map(\.id)
        for (index, item) in items.enumerated() {
            let button = stackButtons[index]
            button.tag = index
            button.title = " \(item.title)"
            button.toolTip = item.title
            if item.isCurrent {
                button.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
                button.attributedTitle = NSAttributedString(
                    string: " \(item.title)",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                        .foregroundColor: NSColor.white,
                    ]
                )
            } else {
                button.layer?.backgroundColor = NSColor.clear.cgColor
                button.attributedTitle = NSAttributedString(
                    string: " \(item.title)",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12),
                        .foregroundColor: NSColor.labelColor,
                    ]
                )
            }
        }
    }

    override func layout() {
        super.layout()

        let w = bounds.width
        let h = bounds.height

        if currentModel?.chromeHidden == true {
            canvasView.frame = CGRect(x: 0, y: 0, width: w, height: h)
            minimalCloseContainer.frame = CGRect(x: max(8, w - 32), y: 8, width: 24, height: 24)
            minimalCloseButton.frame = CGRect(x: 0, y: 0, width: 24, height: 24)

            if !minimalBadgeContainer.isHidden {
                let textSize = minimalBadgeLabel.intrinsicContentSize
                minimalBadgeContainer.frame = CGRect(
                    x: 8,
                    y: 8,
                    width: textSize.width + 12,
                    height: textSize.height + 6
                )
                minimalBadgeLabel.frame = CGRect(
                    x: 6,
                    y: 3,
                    width: textSize.width,
                    height: textSize.height
                )
            }
            return
        }

        headerContainer.frame = CGRect(x: 0, y: 0, width: w, height: Self.headerHeight)
        activeLineView.frame = CGRect(x: 0, y: Self.headerHeight, width: w, height: 2)
        canvasView.frame = CGRect(
            x: 0,
            y: Self.canvasTopOffset,
            width: w,
            height: max(0, h - Self.canvasTopOffset)
        )

        var leftX: CGFloat = 4
        if !focusBadge.isHidden {
            let badgeSize = focusBadge.intrinsicContentSize
            focusBadge.frame = CGRect(
                x: leftX,
                y: (Self.headerHeight - badgeSize.height) / 2,
                width: badgeSize.width,
                height: badgeSize.height
            )
            leftX += badgeSize.width + 4
        }

        if !lockBadge.isHidden {
            let badgeSize = lockBadge.intrinsicContentSize
            lockBadge.frame = CGRect(
                x: leftX,
                y: (Self.headerHeight - badgeSize.height) / 2,
                width: badgeSize.width,
                height: badgeSize.height
            )
            leftX += badgeSize.width + 4
        }

        let closeSize: CGFloat = 22
        let closeX = max(leftX, w - closeSize - 2)
        closeButton.frame = CGRect(
            x: closeX,
            y: (Self.headerHeight - closeSize) / 2,
            width: closeSize,
            height: closeSize
        )

        let rightLimit = closeX - 4
        if !stackTabsView.isHidden {
            let detailsWidth = min(Self.stackDetailsReservedWidth, max(0, rightLimit - leftX))
            let detailsX = max(leftX, rightLimit - detailsWidth - 4)
            let labelHeight = stackDetailsLabel.intrinsicContentSize.height
            stackDetailsLabel.frame = CGRect(
                x: detailsX,
                y: (Self.headerHeight - labelHeight) / 2,
                width: detailsWidth,
                height: labelHeight
            )
            let tabsWidth = max(0, detailsX - leftX - 8)
            stackTabsView.frame = CGRect(x: leftX, y: 2, width: tabsWidth, height: Self.headerHeight - 4)
        } else {
            let labelHeight = titleLabel.intrinsicContentSize.height
            titleLabel.frame = CGRect(
                x: leftX,
                y: (Self.headerHeight - labelHeight) / 2,
                width: max(0, rightLimit - leftX),
                height: labelHeight
            )
        }
    }

    private func buildContextMenu() -> NSMenu? {
        guard let model = currentModel else {
            return nil
        }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let focusItem = NSMenuItem(title: "Focus Image (Enter)", action: #selector(menuToggleFocus), keyEquivalent: "")
        focusItem.target = self
        focusItem.state = model.isFocused ? .on : .off
        menu.addItem(focusItem)

        let lockItem = NSMenuItem(title: "Lock Synchronization (L)", action: #selector(menuToggleLock), keyEquivalent: "")
        lockItem.target = self
        lockItem.state = model.pane.isSynchronizationLocked ? .on : .off
        menu.addItem(lockItem)

        menu.addItem(.separator())

        if model.pane.entry.isSource {
            let copyItem = NSMenuItem(title: "Copy Path (⌘C)", action: #selector(menuCopyPath), keyEquivalent: "")
            copyItem.target = self
            menu.addItem(copyItem)

            let revealItem = NSMenuItem(title: "Reveal in Finder", action: #selector(menuRevealInFinder), keyEquivalent: "")
            revealItem.target = self
            menu.addItem(revealItem)

            menu.addItem(.separator())
        }

        let moveLeftItem = NSMenuItem(title: "Move Left (⌘←)", action: #selector(menuMoveLeft), keyEquivalent: "")
        moveLeftItem.target = self
        moveLeftItem.isEnabled = model.canMove
        menu.addItem(moveLeftItem)

        let moveRightItem = NSMenuItem(title: "Move Right (⌘→)", action: #selector(menuMoveRight), keyEquivalent: "")
        moveRightItem.target = self
        moveRightItem.isEnabled = model.canMove
        menu.addItem(moveRightItem)

        if model.pane.entry.isHeatmap {
            menu.addItem(.separator())
            let exportItem = NSMenuItem(title: "Export Heatmap…", action: #selector(menuExportHeatmap), keyEquivalent: "")
            exportItem.target = self
            menu.addItem(exportItem)
        }

        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: "Close File (⌘W)", action: #selector(closeClicked), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)

        return menu
    }

    @objc private func closeClicked() {
        actions.onRemove(entryID)
    }

    @objc private func stackTabClicked(_ sender: NSButton) {
        let idx = sender.tag
        guard stackButtonIDs.indices.contains(idx) else { return }
        actions.onActivate(stackButtonIDs[idx])
    }

    @objc private func menuToggleFocus() {
        actions.onToggleFocus(entryID)
    }

    @objc private func menuToggleLock() {
        actions.onToggleLock(entryID)
    }

    @objc private func menuCopyPath() {
        if let url = currentModel?.pane.entry.sourceURL {
            actions.onCopyPath(url)
        }
    }

    @objc private func menuRevealInFinder() {
        if let url = currentModel?.pane.entry.sourceURL {
            actions.onRevealInFinder(url)
        }
    }

    @objc private func menuMoveLeft() {
        actions.onMove(entryID, -1)
    }

    @objc private func menuMoveRight() {
        actions.onMove(entryID, 1)
    }

    @objc private func menuExportHeatmap() {
        actions.onExportHeatmap(entryID)
    }
}
