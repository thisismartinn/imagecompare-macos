import AppKit
import ImageCompareCore

enum MainMenuBuilder {
    static func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        appMenu.addItem(withTitle: "About \(AppInfo.applicationName)", action: #selector(AppDelegate.showAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide \(AppInfo.applicationName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthersItem = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit \(AppInfo.applicationName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu

        fileMenu.addItem(withTitle: "Open Images…", action: #selector(MainWindowController.openImages(_:)), keyEquivalent: "o")
        fileMenu.addItem(withTitle: "Export Heatmap…", action: #selector(MainWindowController.exportActiveHeatmap(_:)), keyEquivalent: "")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Active Image", action: #selector(MainWindowController.closeActiveImageOrWindow(_:)), keyEquivalent: "w")
        let closeWindowItem = fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "W")
        closeWindowItem.keyEquivalentModifierMask = [.command, .shift]

        // Edit Menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu

        editMenu.addItem(withTitle: "Copy Image Path", action: #selector(MainWindowController.copyActiveImagePath(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Reveal in Finder", action: #selector(MainWindowController.revealActiveImageInFinder(_:)), keyEquivalent: "")

        // View Menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu

        viewMenu.addItem(withTitle: "Toggle Best Fit / 100%", action: #selector(MainWindowController.toggleBestFit100(_:)), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Side-by-Side View", action: #selector(MainWindowController.selectSideBySideView(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Grid View", action: #selector(MainWindowController.selectGridView(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Stacked View", action: #selector(MainWindowController.toggleStackedView(_:)), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Sync Pan & Zoom", action: #selector(MainWindowController.toggleSyncEnabled(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Relative Sync Across Resolutions", action: #selector(MainWindowController.toggleRelativeSync(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Lock Synchronization", action: #selector(MainWindowController.toggleLockActivePane(_:)), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Faithful Color Profile", action: #selector(MainWindowController.toggleColorMode(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Build Heatmap", action: #selector(MainWindowController.buildHeatmap(_:)), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Hide UI Chrome", action: #selector(MainWindowController.toggleChromeHidden(_:)), keyEquivalent: ".")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Focus Active Image", action: #selector(MainWindowController.toggleFocusActivePane(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Exit Focus", action: #selector(MainWindowController.exitFocus(_:)), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Previous Image", action: #selector(MainWindowController.selectPreviousImage(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: "Next Image", action: #selector(MainWindowController.selectNextImage(_:)), keyEquivalent: "")

        let leftArrow = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        let rightArrow = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        viewMenu.addItem(withTitle: "Move Image Left", action: #selector(MainWindowController.moveActiveImageLeft(_:)), keyEquivalent: leftArrow)
        viewMenu.addItem(withTitle: "Move Image Right", action: #selector(MainWindowController.moveActiveImageRight(_:)), keyEquivalent: rightArrow)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        let fullScreenItem = windowMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreenItem.keyEquivalentModifierMask = [.command, .control]

        // Help Menu
        let helpMenuItem = NSMenuItem()
        mainMenu.addItem(helpMenuItem)
        let helpMenu = NSMenu(title: "Help")
        helpMenuItem.submenu = helpMenu
        NSApp.helpMenu = helpMenu

        helpMenu.addItem(withTitle: "\(AppInfo.applicationName) on GitHub", action: #selector(AppDelegate.openGitHubPage(_:)), keyEquivalent: "")

        return mainMenu
    }
}
