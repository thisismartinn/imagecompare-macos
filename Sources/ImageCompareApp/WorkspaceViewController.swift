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

final class WorkspaceViewController: NSViewController {
    let controller: WorkspaceController
    weak var windowController: MainWindowController?

    private let rootDropView = DropContainerView()
    private let panesGridView = PanesGridView()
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
        controller.onWarning = { message in
            NSLog("ImageCompare warning: %@", message)
        }
    }

    func reloadWorkspaceUI() {
        emptyStateBox.isHidden = !controller.panes.isEmpty
        panesGridView.update(controller: controller, actions: paneActions)
        windowController?.syncToolbarState()
    }

    @objc private func openRepositoryURL() {
        NSWorkspace.shared.open(AppInfo.repositoryURL)
    }
}
