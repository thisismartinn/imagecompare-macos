import AppKit
import ImageCompareCore

private final class DropContainerView: NSView {
    var onDragStateChanged: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else {
            return []
        }
        onDragStateChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender.draggingPasteboard)
        return urls.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragStateChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDragStateChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragStateChanged?(false)
        let urls = extractFileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else {
            return false
        }
        onFilesDropped?(urls)
        return true
    }

    private func extractFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]
        return (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }
}

private final class MinimalControlsBar: NSVisualEffectView {
    var onPreviousImage: (() -> Void)?
    var onNextImage: (() -> Void)?
    var onToggleGridMode: (() -> Void)?
    var onToggleSync: (() -> Void)?
    var onToggleZoomFit: (() -> Void)?
    var onOpenImages: (() -> Void)?
    var onShowChrome: (() -> Void)?

    private let stackView = NSStackView()
    private let prevButton = NonFocusingButton()
    private let nextButton = NonFocusingButton()
    private let viewModeButton = NonFocusingButton()
    private let syncButton = NonFocusingButton()
    private let zoomButton = NonFocusingButton()
    private let openButton = NonFocusingButton()
    private let showChromeButton = NonFocusingButton()
    private var trackingArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    init() {
        super.init(frame: .zero)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        material = .hudWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        alphaValue = 0.68

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 2
        stackView.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        configureButton(prevButton, symbol: "chevron.left", toolTip: "Previous Image (←)", action: #selector(handlePrev))
        configureButton(nextButton, symbol: "chevron.right", toolTip: "Next Image (→)", action: #selector(handleNext))
        configureButton(viewModeButton, symbol: "square.grid.2x2", toolTip: "Toggle Grid View (G)", action: #selector(handleViewMode))
        configureButton(syncButton, symbol: "link.circle.fill", toolTip: "Toggle Pan & Zoom Sync (S)", action: #selector(handleSync))
        configureButton(zoomButton, symbol: "1.magnifyingglass", toolTip: "Toggle Best Fit / 100% (F)", action: #selector(handleZoom))
        configureButton(openButton, symbol: "photo.badge.plus", toolTip: "Open Images (O)", action: #selector(handleOpen))
        configureButton(showChromeButton, symbol: "eye", toolTip: "Show UI Chrome (Tab)", action: #selector(handleShowChrome))

        for button in [prevButton, nextButton, viewModeButton, syncButton, zoomButton, openButton, showChromeButton] {
            stackView.addArrangedSubview(button)
        }
    }

    private func configureButton(_ button: NonFocusingButton, symbol: String, toolTip: String, action: Selector) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.toolTip = toolTip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(config)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 28),
            button.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    func update(controller: WorkspaceController) {
        isHidden = !controller.chromeHidden

        let canStep = controller.panes.count > 1 && controller.focusedEntryID == nil
        prevButton.isHidden = !canStep
        nextButton.isHidden = !canStep

        let showGridButton = controller.canToggleGridAction || controller.layoutMode == .grid
        viewModeButton.isHidden = !showGridButton
        if showGridButton {
            let isGrid = (controller.layoutMode == .grid)
            let symbol = isGrid ? "square.grid.2x2.fill" : "square.grid.2x2"
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            viewModeButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Toggle Grid View")?
                .withSymbolConfiguration(config)
            viewModeButton.contentTintColor = isGrid ? .controlAccentColor : .white
            viewModeButton.toolTip = isGrid
                ? "Grid View: On — Switch to Side-by-Side (G)"
                : "Switch to Grid View (G)"
        }

        let showSyncButton = controller.panes.count > 1 || !controller.syncEnabled
        syncButton.isHidden = !showSyncButton
        if showSyncButton {
            let syncOn = controller.syncEnabled
            let symbol = syncOn ? "link.circle.fill" : "link"
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            syncButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Toggle Pan & Zoom Sync")?
                .withSymbolConfiguration(config)
            syncButton.contentTintColor = syncOn ? .controlAccentColor : NSColor.white.withAlphaComponent(0.65)
            syncButton.toolTip = syncOn
                ? "Pan & Zoom Sync: On (S)"
                : "Pan & Zoom Sync: Off — Independent Pan/Zoom (S)"
        }

        zoomButton.isHidden = !controller.canBestFitAction
        if controller.canBestFitAction {
            let symbol = controller.isActivePaneAtBestFit ? "1.magnifyingglass" : "arrow.up.left.and.arrow.down.right"
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            zoomButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Toggle Best Fit / 100%")?
                .withSymbolConfiguration(config)
            zoomButton.contentTintColor = .white
            zoomButton.toolTip = "Zoom: \(controller.activeZoomReadout) — Toggle Best Fit / 100% (F)"
        }

        openButton.isHidden = !controller.panes.isEmpty
        showChromeButton.isHidden = false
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
        animator().alphaValue = 0.96
    }

    override func mouseExited(with event: NSEvent) {
        animator().alphaValue = 0.68
    }

    @objc private func handlePrev() { onPreviousImage?() }
    @objc private func handleNext() { onNextImage?() }
    @objc private func handleViewMode() { onToggleGridMode?() }
    @objc private func handleSync() { onToggleSync?() }
    @objc private func handleZoom() { onToggleZoomFit?() }
    @objc private func handleOpen() { onOpenImages?() }
    @objc private func handleShowChrome() { onShowChrome?() }
}

final class WorkspaceViewController: NSViewController {
    let controller: WorkspaceController
    weak var windowController: MainWindowController?

    private let rootDropView = DropContainerView()
    private let panesGridView = PanesGridView()
    private let minimalControlsBar = MinimalControlsBar()
    private let emptyStateBox = NSVisualEffectView()
    private let emptyTitleLabel = NSTextField(labelWithString: "Drop images here or click Open")
    private let emptyRepoButton = NonFocusingButton()
    private let dropOverlayView = NSVisualEffectView()
    private let dropOverlayCard = NSVisualEffectView()
    private let dropOverlayLabel = NSTextField(labelWithString: "Drop images to import")

    private lazy var paneActions = ComparisonPaneActions(
        onActivate: { [weak self] id in self?.controller.activateEntry(id: id) },
        onRemove: { [weak self] id in self?.controller.removeEntry(id: id) },
        onCopyPath: { [weak self] url in self?.windowController?.copyPathToClipboard(url) },
        onRevealInFinder: { [weak self] url in self?.windowController?.revealInFinder(url) },
        onMove: { [weak self] id, dir in self?.controller.moveEntry(id: id, direction: dir) },
        onExportHeatmap: { [weak self] id in self?.windowController?.exportHeatmap(entryID: id) },
        onToggleFocus: { [weak self] id in self?.controller.toggleFocus(entryID: id) },
        onToggleLock: { [weak self] id in self?.controller.toggleLock(entryID: id) },
        onZoom: { [weak self] id, point, mult in self?.controller.handleUserZoom(paneID: id, viewportPoint: point, multiplier: mult) },
        onPan: { [weak self] id, delta in self?.controller.handleUserPan(paneID: id, viewportDelta: delta) },
        onGeometryChanged: { [weak self] id, size, scale in self?.controller.updateViewportGeometry(paneID: id, pointSize: size, backingScaleFactor: scale) }
    )

    init(controller: WorkspaceController) {
        self.controller = controller
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = rootDropView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
        setupCallbacks()
        reloadWorkspaceUI()
    }

    private func setupViews() {
        rootDropView.onDragStateChanged = { [weak self] dragging in
            self?.dropOverlayView.isHidden = !dragging
        }
        rootDropView.onFilesDropped = { [weak self] urls in
            self?.controller.importImageURLs(urls)
        }

        panesGridView.translatesAutoresizingMaskIntoConstraints = false
        rootDropView.addSubview(panesGridView)

        minimalControlsBar.translatesAutoresizingMaskIntoConstraints = false
        minimalControlsBar.onPreviousImage = { [weak self] in self?.controller.stepImage(step: -1) }
        minimalControlsBar.onNextImage = { [weak self] in self?.controller.stepImage(step: 1) }
        minimalControlsBar.onToggleGridMode = { [weak self] in self?.controller.toggleGridMode() }
        minimalControlsBar.onToggleSync = { [weak self] in self?.controller.toggleSyncEnabled() }
        minimalControlsBar.onToggleZoomFit = { [weak self] in self?.controller.toggleZoomFit() }
        minimalControlsBar.onOpenImages = { [weak self] in self?.windowController?.openImages(nil) }
        minimalControlsBar.onShowChrome = { [weak self] in self?.controller.setChromeHidden(false) }
        rootDropView.addSubview(minimalControlsBar)

        emptyStateBox.translatesAutoresizingMaskIntoConstraints = false
        emptyStateBox.material = .hudWindow
        emptyStateBox.state = .active
        emptyStateBox.wantsLayer = true
        emptyStateBox.layer?.cornerRadius = 10
        rootDropView.addSubview(emptyStateBox)

        emptyTitleLabel.font = .systemFont(ofSize: 13)
        emptyTitleLabel.textColor = .labelColor
        emptyTitleLabel.alignment = .center

        let repoText = AppInfo.repositoryURL.absoluteString.replacingOccurrences(of: "https://", with: "")
        emptyRepoButton.isBordered = false
        emptyRepoButton.attributedTitle = NSAttributedString(
            string: repoText,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ]
        )
        emptyRepoButton.target = self
        emptyRepoButton.action = #selector(openRepositoryURL)

        let emptyStack = NSStackView(views: [emptyTitleLabel, emptyRepoButton])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = 6
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyStateBox.addSubview(emptyStack)

        dropOverlayView.translatesAutoresizingMaskIntoConstraints = false
        dropOverlayView.material = .fullScreenUI
        dropOverlayView.blendingMode = .withinWindow
        dropOverlayView.state = .active
        dropOverlayView.isHidden = true
        rootDropView.addSubview(dropOverlayView)

        dropOverlayCard.translatesAutoresizingMaskIntoConstraints = false
        dropOverlayCard.material = .popover
        dropOverlayCard.state = .active
        dropOverlayCard.wantsLayer = true
        dropOverlayCard.layer?.cornerRadius = 10
        dropOverlayView.addSubview(dropOverlayCard)

        dropOverlayLabel.font = .systemFont(ofSize: 14, weight: .medium)
        dropOverlayLabel.textColor = .labelColor
        dropOverlayLabel.translatesAutoresizingMaskIntoConstraints = false
        dropOverlayCard.addSubview(dropOverlayLabel)

        NSLayoutConstraint.activate([
            panesGridView.leadingAnchor.constraint(equalTo: rootDropView.leadingAnchor),
            panesGridView.trailingAnchor.constraint(equalTo: rootDropView.trailingAnchor),
            panesGridView.topAnchor.constraint(equalTo: rootDropView.topAnchor),
            panesGridView.bottomAnchor.constraint(equalTo: rootDropView.bottomAnchor),

            minimalControlsBar.trailingAnchor.constraint(equalTo: rootDropView.trailingAnchor, constant: -14),
            minimalControlsBar.bottomAnchor.constraint(equalTo: rootDropView.bottomAnchor, constant: -14),

            emptyStateBox.centerXAnchor.constraint(equalTo: rootDropView.centerXAnchor),
            emptyStateBox.centerYAnchor.constraint(equalTo: rootDropView.centerYAnchor),
            emptyStack.leadingAnchor.constraint(equalTo: emptyStateBox.leadingAnchor, constant: 20),
            emptyStack.trailingAnchor.constraint(equalTo: emptyStateBox.trailingAnchor, constant: -20),
            emptyStack.topAnchor.constraint(equalTo: emptyStateBox.topAnchor, constant: 16),
            emptyStack.bottomAnchor.constraint(equalTo: emptyStateBox.bottomAnchor, constant: -16),

            dropOverlayView.leadingAnchor.constraint(equalTo: rootDropView.leadingAnchor),
            dropOverlayView.trailingAnchor.constraint(equalTo: rootDropView.trailingAnchor),
            dropOverlayView.topAnchor.constraint(equalTo: rootDropView.topAnchor),
            dropOverlayView.bottomAnchor.constraint(equalTo: rootDropView.bottomAnchor),

            dropOverlayCard.centerXAnchor.constraint(equalTo: dropOverlayView.centerXAnchor),
            dropOverlayCard.centerYAnchor.constraint(equalTo: dropOverlayView.centerYAnchor),
            dropOverlayLabel.leadingAnchor.constraint(equalTo: dropOverlayCard.leadingAnchor, constant: 18),
            dropOverlayLabel.trailingAnchor.constraint(equalTo: dropOverlayCard.trailingAnchor, constant: -18),
            dropOverlayLabel.topAnchor.constraint(equalTo: dropOverlayCard.topAnchor, constant: 12),
            dropOverlayLabel.bottomAnchor.constraint(equalTo: dropOverlayCard.bottomAnchor, constant: -12),
        ])
    }

    private func setupCallbacks() {
        controller.onStateChanged = { [weak self] in
            self?.reloadWorkspaceUI()
        }
        controller.onViewportsChanged = { [weak self] in
            self?.reloadViewportsOnly()
        }
        controller.onWarning = { message in
            NSLog("ImageCompare warning: %@", message)
        }
    }

    func reloadWorkspaceUI() {
        emptyStateBox.isHidden = !controller.panes.isEmpty
        panesGridView.update(controller: controller, actions: paneActions)
        minimalControlsBar.update(controller: controller)
        windowController?.applyChromeVisibility(hidden: controller.chromeHidden)
        windowController?.syncToolbarState()
    }

    private func reloadViewportsOnly() {
        panesGridView.updateViewports(controller: controller)
        minimalControlsBar.update(controller: controller)
        windowController?.syncZoomReadoutOnly()
    }

    @objc private func openRepositoryURL() {
        NSWorkspace.shared.open(AppInfo.repositoryURL)
    }
}
