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

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSToolbarItemValidation, NSMenuItemValidation {
    private static let toolbarIdentifier = NSToolbar.Identifier("ImageCompareMainToolbar")
    private static let openItemID = NSToolbarItem.Identifier("open")
    private static let heatmapItemID = NSToolbarItem.Identifier("heatmap")
    private static let colorModeItemID = NSToolbarItem.Identifier("colorMode")
    private static let zoomFitItemID = NSToolbarItem.Identifier("zoomFit")
    private static let gridItemID = NSToolbarItem.Identifier("grid")
    private static let syncItemID = NSToolbarItem.Identifier("sync")
    private static let toggleChromeItemID = NSToolbarItem.Identifier("toggleChrome")

    let workspaceController: WorkspaceController
    private let workspaceViewController: WorkspaceViewController

    private var openItem: NSToolbarItem?
    private var heatmapItem: NSToolbarItem?
    private var colorModeItem: NSToolbarItem?
    private var zoomFitItem: NSToolbarItem?
    private var gridItem: NSToolbarItem?
    private var syncItem: NSToolbarItem?
    private var toggleChromeItem: NSToolbarItem?

    private var appliedChromeState: (hidden: Bool, fullScreen: Bool)?
    private var isInFullScreen: Bool = false
    private var lastSubtitle: String = ""
    private var lastZoomWasBestFit: Bool?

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
        window.title = AppInfo.applicationName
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
        applyChromeVisibility(hidden: workspaceController.chromeHidden)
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

    // MARK: - Chrome Visibility & Full Screen

    func applyChromeVisibility(hidden: Bool) {
        guard let window else {
            return
        }
        let inFullScreen = isInFullScreen || window.styleMask.contains(.fullScreen)
        if let appliedChromeState,
           appliedChromeState.hidden == hidden && appliedChromeState.fullScreen == inFullScreen {
            return
        }
        appliedChromeState = (hidden, inFullScreen)

        let windowButtons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        if hidden {
            window.toolbar?.isVisible = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = !inFullScreen
            window.styleMask.insert(.fullSizeContentView)
            window.backgroundColor = .black
            window.isMovableByWindowBackground = false
            for buttonType in windowButtons {
                window.standardWindowButton(buttonType)?.isHidden = !inFullScreen
            }
        } else {
            for buttonType in windowButtons {
                window.standardWindowButton(buttonType)?.isHidden = false
            }
            window.styleMask.remove(.fullSizeContentView)
            window.titlebarAppearsTransparent = false
            window.titleVisibility = .visible
            window.toolbar?.isVisible = true
            window.backgroundColor = .windowBackgroundColor
            window.isMovableByWindowBackground = false
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        isInFullScreen = true
        appliedChromeState = nil
        applyChromeVisibility(hidden: workspaceController.chromeHidden)
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        isInFullScreen = true
        appliedChromeState = nil
        applyChromeVisibility(hidden: workspaceController.chromeHidden)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        isInFullScreen = false
        appliedChromeState = nil
        applyChromeVisibility(hidden: workspaceController.chromeHidden)
    }

    // MARK: - Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            Self.openItemID,
            .flexibleSpace,
            Self.heatmapItemID,
            Self.colorModeItemID,
            Self.zoomFitItemID,
            Self.gridItemID,
            Self.syncItemID,
            Self.toggleChromeItemID,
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
        item.isBordered = true
        item.target = self

        switch itemIdentifier {
        case Self.openItemID:
            item.label = "Open"
            item.toolTip = "Open Images (O)"
            item.image = symbolImage("photo.badge.plus", description: "Open Images")
            item.action = #selector(openImages(_:))
            openItem = item
        case Self.heatmapItemID:
            item.label = "Heatmap"
            item.toolTip = "Build SSIM Heatmap (B)"
            item.image = symbolImage("square.on.square.intersection.dashed", description: "Build Heatmap")
            item.action = #selector(buildHeatmap(_:))
            heatmapItem = item
        case Self.colorModeItemID:
            item.label = "Color Profile"
            item.toolTip = "Color Profile: Faithful (R) — Click for Raw"
            item.image = symbolImage("paintpalette.fill", description: "Color Profile")
            item.action = #selector(toggleColorMode(_:))
            colorModeItem = item
        case Self.zoomFitItemID:
            item.label = "Zoom"
            item.toolTip = "Toggle Best Fit / 100% (F)"
            item.image = symbolImage("1.magnifyingglass", description: "Zoom")
            item.action = #selector(toggleBestFit100(_:))
            zoomFitItem = item
        case Self.gridItemID:
            item.label = "Grid View"
            item.toolTip = "Toggle Grid View (G)"
            item.image = symbolImage("square.grid.2x2", description: "Grid View")
            item.action = #selector(toggleGridView(_:))
            gridItem = item
        case Self.syncItemID:
            item.label = "Sync Pan & Zoom"
            item.toolTip = "Sync Pan & Zoom: On (S)"
            item.image = symbolImage("link.circle.fill", description: "Sync Pan & Zoom")
            item.action = #selector(toggleSyncEnabled(_:))
            syncItem = item
        case Self.toggleChromeItemID:
            item.label = "Hide UI Chrome"
            item.toolTip = "Hide UI Chrome (Tab)"
            item.image = symbolImage("eye.slash", description: "Hide UI Chrome")
            item.action = #selector(toggleChromeHidden(_:))
            toggleChromeItem = item
        default:
            return nil
        }

        syncToolbarState()
        return item
    }

    private func symbolImage(
        _ name: String,
        description: String,
        tinted: Bool = false
    ) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: description) else {
            return nil
        }
        if tinted {
            let config = NSImage.SymbolConfiguration(paletteColors: [.controlAccentColor])
            return image.withSymbolConfiguration(config)
        }
        return image
    }

    func syncToolbarState() {
        if workspaceController.heatmapInProgress {
            heatmapItem?.image = symbolImage("hourglass", description: "Building Heatmap")
            heatmapItem?.toolTip = "Building Heatmap…"
        } else {
            heatmapItem?.image = symbolImage("square.on.square.intersection.dashed", description: "Build Heatmap")
            heatmapItem?.toolTip = "Build SSIM Heatmap (B)"
        }

        let faithful = workspaceController.applyColorProfile
        colorModeItem?.image = symbolImage(
            faithful ? "paintpalette.fill" : "paintpalette",
            description: "Color Profile",
            tinted: workspaceController.canBestFitAction && faithful
        )
        colorModeItem?.toolTip = faithful
            ? "Color Profile: Faithful (R) — Click for Raw"
            : "Color Profile: Raw (R) — Click for Faithful"

        let gridOn = workspaceController.layoutMode == .grid
        gridItem?.image = symbolImage(
            gridOn ? "square.grid.2x2.fill" : "square.grid.2x2",
            description: "Grid View",
            tinted: (workspaceController.canToggleGridAction || gridOn) && gridOn
        )
        gridItem?.toolTip = gridOn
            ? "Grid View: On — Click for Side-by-Side (G)"
            : "Grid View (G)"

        let syncOn = workspaceController.syncEnabled
        let showSyncActive = syncOn && !workspaceController.panes.isEmpty
        syncItem?.image = symbolImage(
            syncOn ? "link.circle.fill" : "link",
            description: "Sync Pan & Zoom",
            tinted: showSyncActive
        )
        syncItem?.toolTip = syncOn
            ? "Sync Pan & Zoom: On (S) — Click for Independent Pan/Zoom"
            : "Sync Pan & Zoom: Off (S) — Click to Re-Enable Sync"

        toggleChromeItem?.image = symbolImage(
            workspaceController.chromeHidden ? "eye" : "eye.slash",
            description: "Toggle UI Chrome"
        )

        lastZoomWasBestFit = nil
        syncZoomReadoutOnly()
        window?.toolbar?.validateVisibleItems()
    }

    func syncZoomReadoutOnly() {
        let subtitle: String
        if workspaceController.panes.isEmpty {
            subtitle = ""
        } else {
            var parts = [
                workspaceController.activeZoomReadout,
                workspaceController.applyColorProfile ? "Faithful" : "Raw",
            ]
            if !workspaceController.syncEnabled {
                parts.append("Sync Off")
            }
            if workspaceController.heatmapInProgress {
                parts.append("Building Heatmap…")
            }
            subtitle = parts.joined(separator: " · ")
        }

        if subtitle != lastSubtitle {
            lastSubtitle = subtitle
            window?.subtitle = subtitle
            zoomFitItem?.toolTip = workspaceController.canBestFitAction
                ? "Zoom: \(workspaceController.activeZoomReadout) — Toggle Best Fit / 100% (F)"
                : "Toggle Best Fit / 100% (F)"
        }

        let isBestFit = workspaceController.isActivePaneAtBestFit
        if lastZoomWasBestFit != isBestFit {
            lastZoomWasBestFit = isBestFit
            let symbol = isBestFit ? "1.magnifyingglass" : "arrow.up.left.and.arrow.down.right"
            zoomFitItem?.image = symbolImage(symbol, description: "Zoom")
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.openItemID, Self.toggleChromeItemID:
            return true
        case Self.heatmapItemID:
            return !workspaceController.heatmapInProgress && workspaceController.canBuildHeatmap
        case Self.colorModeItemID, Self.zoomFitItemID:
            return workspaceController.canBestFitAction
        case Self.gridItemID:
            return workspaceController.canToggleGridAction || workspaceController.layoutMode == .grid
        case Self.syncItemID:
            return workspaceController.panes.count > 1 || !workspaceController.syncEnabled
        default:
            return true
        }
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
        case 48:  // Tab
            toggleChromeHidden(nil)
            return true
        case 36, 76:  // Return, Keypad Enter
            workspaceController.toggleFocusActivePane()
            return true
        case 53:  // Escape
            if workspaceController.focusedEntryID != nil {
                workspaceController.clearFocus()
                return true
            }
            if workspaceController.chromeHidden {
                workspaceController.setChromeHidden(false)
                return true
            }
            return false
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
        case "g":
            toggleGridView(nil)
            return true
        case "v":
            toggleStackedView(nil)
            return true
        case "s":
            toggleSyncEnabled(nil)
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

    @objc func selectSideBySideView(_ sender: Any?) {
        if !workspaceController.panes.isEmpty {
            workspaceController.setLayoutMode(.sideBySide)
        }
    }

    @objc func toggleGridView(_ sender: Any?) {
        if workspaceController.canToggleGridAction || workspaceController.layoutMode == .grid {
            workspaceController.toggleGridMode()
        }
    }

    @objc func selectGridView(_ sender: Any?) {
        if workspaceController.canToggleGridAction || workspaceController.layoutMode == .grid {
            workspaceController.setLayoutMode(.grid)
        }
    }

    @objc func toggleStackedView(_ sender: Any?) {
        if workspaceController.canOverlayAction || workspaceController.overlayModeEnabled {
            workspaceController.toggleOverlayMode()
        }
    }

    @objc func toggleSyncEnabled(_ sender: Any?) {
        workspaceController.toggleSyncEnabled()
    }

    @objc func toggleRelativeSync(_ sender: Any?) {
        workspaceController.toggleMatchZoom()
    }

    @objc func toggleChromeHidden(_ sender: Any?) {
        workspaceController.toggleChromeHidden()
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
        case #selector(selectSideBySideView(_:)):
            menuItem.state = workspaceController.layoutMode == .sideBySide ? .on : .off
            return !workspaceController.panes.isEmpty
        case #selector(selectGridView(_:)):
            menuItem.state = workspaceController.layoutMode == .grid ? .on : .off
            return workspaceController.canToggleGridAction || workspaceController.layoutMode == .grid
        case #selector(toggleGridView(_:)):
            menuItem.state = workspaceController.layoutMode == .grid ? .on : .off
            return workspaceController.canToggleGridAction || workspaceController.layoutMode == .grid
        case #selector(toggleStackedView(_:)):
            menuItem.state = workspaceController.layoutMode == .stacked ? .on : .off
            return workspaceController.canOverlayAction || workspaceController.overlayModeEnabled
        case #selector(toggleSyncEnabled(_:)):
            menuItem.state = workspaceController.syncEnabled ? .on : .off
            return true
        case #selector(toggleRelativeSync(_:)):
            menuItem.state = workspaceController.matchZoomEnabled ? .on : .off
            return workspaceController.syncEnabled
        case #selector(toggleColorMode(_:)):
            menuItem.state = workspaceController.applyColorProfile ? .on : .off
            return workspaceController.canBestFitAction
        case #selector(buildHeatmap(_:)):
            menuItem.title = workspaceController.heatmapInProgress ? "Building Heatmap…" : "Build Heatmap"
            return !workspaceController.heatmapInProgress && workspaceController.canBuildHeatmap
        case #selector(toggleChromeHidden(_:)):
            menuItem.title = workspaceController.chromeHidden ? "Show UI Chrome" : "Hide UI Chrome"
            menuItem.state = workspaceController.chromeHidden ? .on : .off
            return true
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
