import AppKit
import ImageCompareCore
import UniformTypeIdentifiers

final class MainWindow: NSWindow {
    weak var keyHandler: MainWindowController?

    override func keyDown(with event: NSEvent) {
        if let keyHandler, keyHandler.handleKeyDown(event) {
            return
        }
        super.keyDown(with: event)
    }
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    private static let toolbarIdentifier = NSToolbar.Identifier("ImageCompareMainToolbar")
    private static let openItemID = NSToolbarItem.Identifier("open")
    private static let heatmapItemID = NSToolbarItem.Identifier("heatmap")
    private static let colorModeItemID = NSToolbarItem.Identifier("colorMode")
    private static let zoomFitItemID = NSToolbarItem.Identifier("zoomFit")
    private static let stackItemID = NSToolbarItem.Identifier("stack")
    private static let relativeSyncItemID = NSToolbarItem.Identifier("relativeSync")

    let workspaceController: WorkspaceController
    private let workspaceViewController: WorkspaceViewController

    private var openButton: NonFocusingButton?
    private var heatmapButton: NonFocusingButton?
    private var colorModeButton: NonFocusingButton?
    private var zoomFitButton: NonFocusingButton?
    private var stackButton: NonFocusingButton?
    private var relativeSyncButton: NonFocusingButton?

    private static let exportTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()

    init(startupOptions: StartupOptions) {
        self.workspaceController = WorkspaceController()
        self.workspaceViewController = WorkspaceViewController(controller: workspaceController)

        let defaultRect = NSRect(x: 0, y: 0, width: 1280, height: 800)
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let window = MainWindow(contentRect: defaultRect, styleMask: styleMask, backing: .buffered, defer: false)
        window.title = "\(AppInfo.applicationName) \(AppInfo.version)"
        window.minSize = NSSize(width: 640, height: 420)
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("ImageCompareMainWindow")

        super.init(window: window)

        window.delegate = self
        window.keyHandler = self
        workspaceViewController.windowController = self
        window.contentViewController = workspaceViewController

        let toolbar = NSToolbar(identifier: Self.toolbarIdentifier)
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        window.toolbar = toolbar

        workspaceController.applyStartupOptions(startupOptions)
        syncToolbarState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func importOpenedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        workspaceController.importImageURLs(urls)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            Self.openItemID,
            .flexibleSpace,
            Self.heatmapItemID,
            Self.colorModeItemID,
            Self.zoomFitItemID,
            Self.stackItemID,
            Self.relativeSyncItemID,
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)

        switch itemIdentifier {
        case Self.openItemID:
            let button = makeToolbarButton(
                title: "Open (o)",
                symbolName: "folder.badge.plus",
                toolTip: "Import images into the workspace",
                toggle: false,
                action: #selector(openImages(_:))
            )
            openButton = button
            item.label = "Open"
            item.view = button
        case Self.heatmapItemID:
            let button = makeToolbarButton(
                title: "Heatmap (b)",
                symbolName: "flame",
                toolTip: "Build a heatmap of the level of difference from two images",
                toggle: false,
                action: #selector(buildHeatmap(_:))
            )
            heatmapButton = button
            item.label = "Heatmap"
            item.view = button
        case Self.colorModeItemID:
            let button = makeToolbarButton(
                title: "Faithful (r)",
                symbolName: "paintpalette",
                toolTip: "Faithful uses color profile metadata; Raw ignores color profile metadata",
                toggle: false,
                action: #selector(toggleColorMode(_:))
            )
            colorModeButton = button
            item.label = "Color Mode"
            item.view = button
        case Self.zoomFitItemID:
            let button = makeToolbarButton(
                title: "100% (f)",
                symbolName: "magnifyingglass",
                toolTip: "Toggle best fit and 100 percent zoom (F)",
                toggle: false,
                action: #selector(toggleBestFit100(_:))
            )
            zoomFitButton = button
            item.label = "Zoom"
            item.view = button
        case Self.stackItemID:
            let button = makeToolbarButton(
                title: "Stack (v)",
                symbolName: "square.stack",
                toolTip: "Stack images and cycle with arrow keys",
                toggle: true,
                action: #selector(toggleStackedView(_:))
            )
            stackButton = button
            item.label = "Stack"
            item.view = button
        case Self.relativeSyncItemID:
            let button = makeToolbarButton(
                title: "Relative Sync (h)",
                symbolName: "link",
                toolTip: "Synchronize zoom and pan proportionally across different image resolutions",
                toggle: true,
                action: #selector(toggleRelativeSync(_:))
            )
            relativeSyncButton = button
            item.label = "Relative Sync"
            item.view = button
        default:
            return nil
        }

        syncToolbarState()
        return item
    }

    private func makeToolbarButton(
        title: String,
        symbolName: String,
        toolTip: String,
        toggle: Bool,
        action: Selector
    ) -> NonFocusingButton {
        let button = NonFocusingButton(title: title, target: self, action: action)
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.font = .systemFont(ofSize: 12)
        button.toolTip = toolTip
        if toggle {
            button.setButtonType(.pushOnPushOff)
            button.bezelStyle = .recessed
            button.showsBorderOnlyWhileMouseInside = true
        } else {
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = .accessoryBarAction
        }
        return button
    }

    func syncToolbarState() {
        heatmapButton?.title = workspaceController.heatmapInProgress ? "Building…" : "Heatmap (b)"
        heatmapButton?.isEnabled = !workspaceController.heatmapInProgress && workspaceController.canBuildHeatmap

        colorModeButton?.title = (workspaceController.applyColorProfile ? "Faithful" : "Raw") + " (r)"
        colorModeButton?.isEnabled = workspaceController.canBestFitAction

        zoomFitButton?.title = "\(workspaceController.activeZoomReadout) (f)"
        zoomFitButton?.isEnabled = workspaceController.canBestFitAction

        stackButton?.isEnabled = workspaceController.canOverlayAction
        stackButton?.state = workspaceController.overlayModeEnabled ? .on : .off
        stackButton?.showsBorderOnlyWhileMouseInside = !workspaceController.overlayModeEnabled

        let canMatchZoom = workspaceController.canMatchZoomAction
        let matchZoomOn = canMatchZoom && workspaceController.matchZoomEnabled
        relativeSyncButton?.isEnabled = canMatchZoom
        relativeSyncButton?.state = matchZoomOn ? .on : .off
        relativeSyncButton?.showsBorderOnlyWhileMouseInside = !matchZoomOn

        updateButtonSize(heatmapButton)
        updateButtonSize(colorModeButton)
        updateButtonSize(zoomFitButton)
        updateButtonSize(stackButton)
        updateButtonSize(relativeSyncButton)
    }

    private func updateButtonSize(_ button: NSButton?) {
        guard let button else { return }
        button.invalidateIntrinsicContentSize()
        button.sizeToFit()
    }

    // MARK: - Keyboard Shortcuts

    func handleKeyDown(_ event: NSEvent) -> Bool {
        if window?.firstResponder is NSTextView {
            return false
        }

        let relevantModifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])

        // Support Ctrl+Left / Ctrl+Right alongside Cmd+Left / Cmd+Right for reordering panes.
        if relevantModifiers == [.control] {
            switch event.keyCode {
            case 123:  // Left Arrow
                workspaceController.moveActiveEntry(direction: -1)
                return true
            case 124:  // Right Arrow
                workspaceController.moveActiveEntry(direction: 1)
                return true
            default:
                return false
            }
        }

        guard relevantModifiers.isEmpty else {
            return false
        }

        switch event.keyCode {
        case 36, 76:  // Return, Keypad Enter
            workspaceController.toggleFocusActivePane()
            return true
        case 53:  // Escape
            workspaceController.clearFocus()
            return true
        case 123:  // Left Arrow
            if workspaceController.focusedEntryID == nil {
                workspaceController.stepImage(step: -1)
                return true
            }
            return false
        case 124:  // Right Arrow
            if workspaceController.focusedEntryID == nil {
                workspaceController.stepImage(step: 1)
                return true
            }
            return false
        default:
            break
        }

        guard let key = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        switch key {
        case "o":
            openImages(nil)
            return true
        case "b":
            buildHeatmap(nil)
            return true
        case "r":
            toggleColorMode(nil)
            return true
        case "f":
            toggleBestFit100(nil)
            return true
        case "v":
            toggleStackedView(nil)
            return true
        case "h":
            toggleRelativeSync(nil)
            return true
        case "l":
            toggleLockActivePane(nil)
            return true
        default:
            return false
        }
    }

    // MARK: - Actions & Panels

    @objc func openImages(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "Open Images"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = ImageSource.supportedImageUTTypes()

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            self?.workspaceController.importImageURLs(panel.urls)
        }

        if let window {
            panel.beginSheetModal(for: window, completionHandler: handleResponse)
        } else if panel.runModal() == .OK {
            handleResponse(.OK)
        }
    }

    @objc func exportActiveHeatmap(_ sender: Any?) {
        if let active = workspaceController.activePane, active.entry.isHeatmap {
            exportHeatmap(entryID: active.id)
            return
        }
        if let heatmapPane = workspaceController.panes.first(where: { $0.entry.isHeatmap }) {
            exportHeatmap(entryID: heatmapPane.id)
        }
    }

    func exportHeatmap(entryID: UUID) {
        guard let pane = workspaceController.pane(for: entryID),
              pane.entry.isHeatmap,
              let heatmapImage = pane.entry.image else {
            return
        }

        let panel = NSSavePanel()
        panel.title = "Export Heatmap"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let timestamp = Self.exportTimestampFormatter.string(from: Date())
        panel.nameFieldStringValue = "imagecompare-heatmap-\(timestamp).png"

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, var url = panel.url else { return }
            if url.pathExtension.isEmpty {
                url.appendPathExtension("png")
            }
            do {
                try ImageComparison.writePNG(heatmapImage, to: url)
            } catch {
                NSLog("Failed to export heatmap: %@", error.localizedDescription)
            }
        }

        if let window {
            panel.beginSheetModal(for: window, completionHandler: handleResponse)
        } else if panel.runModal() == .OK {
            handleResponse(.OK)
        }
    }

    func copyPathToClipboard(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func copyActiveImagePath(_ sender: Any?) {
        guard let url = workspaceController.activePane?.entry.sourceURL else {
            return
        }
        copyPathToClipboard(url)
    }

    @objc func revealActiveImageInFinder(_ sender: Any?) {
        guard let url = workspaceController.activePane?.entry.sourceURL else {
            return
        }
        revealInFinder(url)
    }

    @objc func closeActiveImageOrWindow(_ sender: Any?) {
        if !workspaceController.panes.isEmpty {
            workspaceController.removeActiveEntry()
        } else {
            window?.performClose(sender)
        }
    }

    @objc func buildHeatmap(_ sender: Any?) {
        workspaceController.buildHeatmap()
    }

    @objc func toggleColorMode(_ sender: Any?) {
        if workspaceController.canBestFitAction {
            workspaceController.toggleColorMode()
        }
    }

    @objc func toggleBestFit100(_ sender: Any?) {
        if workspaceController.canBestFitAction {
            workspaceController.toggleZoomFit()
        }
    }

    @objc func toggleStackedView(_ sender: Any?) {
        if workspaceController.canOverlayAction || workspaceController.overlayModeEnabled {
            workspaceController.toggleOverlayMode()
        }
    }

    @objc func toggleRelativeSync(_ sender: Any?) {
        if workspaceController.canMatchZoomAction {
            workspaceController.toggleMatchZoom()
        }
    }

    @objc func toggleFocusActivePane(_ sender: Any?) {
        workspaceController.toggleFocusActivePane()
    }

    @objc func exitFocus(_ sender: Any?) {
        workspaceController.clearFocus()
    }

    @objc func toggleLockActivePane(_ sender: Any?) {
        workspaceController.toggleLockActivePane()
    }

    @objc func selectPreviousImage(_ sender: Any?) {
        workspaceController.stepImage(step: -1)
    }

    @objc func selectNextImage(_ sender: Any?) {
        workspaceController.stepImage(step: 1)
    }

    @objc func moveActiveImageLeft(_ sender: Any?) {
        workspaceController.moveActiveEntry(direction: -1)
    }

    @objc func moveActiveImageRight(_ sender: Any?) {
        workspaceController.moveActiveEntry(direction: 1)
    }

    // MARK: - Menu Validation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(openImages(_:)):
            return true
        case #selector(closeActiveImageOrWindow(_:)):
            menuItem.title = workspaceController.panes.isEmpty ? "Close Window" : "Close Active Image"
            return true
        case #selector(exportActiveHeatmap(_:)):
            return workspaceController.panes.contains(where: { $0.entry.isHeatmap })
        case #selector(copyActiveImagePath(_:)), #selector(revealActiveImageInFinder(_:)):
            return workspaceController.activePane?.entry.isSource == true
        case #selector(toggleBestFit100(_:)):
            return workspaceController.canBestFitAction
        case #selector(toggleStackedView(_:)):
            menuItem.state = workspaceController.overlayModeEnabled ? .on : .off
            return workspaceController.canOverlayAction || workspaceController.overlayModeEnabled
        case #selector(toggleRelativeSync(_:)):
            let enabled = workspaceController.canMatchZoomAction
            menuItem.state = (enabled && workspaceController.matchZoomEnabled) ? .on : .off
            return enabled
        case #selector(toggleColorMode(_:)):
            menuItem.state = workspaceController.applyColorProfile ? .on : .off
            return workspaceController.canBestFitAction
        case #selector(buildHeatmap(_:)):
            menuItem.title = workspaceController.heatmapInProgress ? "Building Heatmap…" : "Build Heatmap"
            return !workspaceController.heatmapInProgress && workspaceController.canBuildHeatmap
        case #selector(toggleFocusActivePane(_:)):
            menuItem.state = workspaceController.focusedEntryID != nil ? .on : .off
            return workspaceController.activePane != nil
        case #selector(exitFocus(_:)):
            return workspaceController.focusedEntryID != nil
        case #selector(toggleLockActivePane(_:)):
            menuItem.state = (workspaceController.activePane?.isSynchronizationLocked == true) ? .on : .off
            return workspaceController.activePane != nil
        case #selector(selectPreviousImage(_:)), #selector(selectNextImage(_:)):
            return !workspaceController.panes.isEmpty && workspaceController.focusedEntryID == nil
        case #selector(moveActiveImageLeft(_:)), #selector(moveActiveImageRight(_:)):
            return !workspaceController.overlayModeEnabled && workspaceController.panes.count > 1 && workspaceController.activePane != nil
        default:
            return true
        }
    }
}
