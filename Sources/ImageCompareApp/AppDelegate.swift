import AppKit
import ImageCompareCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let startupOptions: StartupOptions
    private var mainWindowController: MainWindowController?
    private var pendingOpenURLs: [URL] = []

    init(startupOptions: StartupOptions) {
        self.startupOptions = startupOptions
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenuBuilder.buildMainMenu()

        let controller = MainWindowController(startupOptions: startupOptions)
        mainWindowController = controller

        if !pendingOpenURLs.isEmpty {
            controller.importOpenedURLs(pendingOpenURLs)
            pendingOpenURLs.removeAll()
        }

        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let mainWindowController else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        mainWindowController.importOpenedURLs(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    @objc func showAboutPanel(_ sender: Any?) {
        let credits = NSAttributedString(
            string: AppInfo.repositoryURL.absoluteString,
            attributes: [
                .link: AppInfo.repositoryURL,
                .font: NSFont.systemFont(ofSize: 11),
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppInfo.applicationName,
            .applicationVersion: AppInfo.version,
            .version: AppInfo.version,
            .credits: credits,
        ])
    }

    @objc func openGitHubPage(_ sender: Any?) {
        NSWorkspace.shared.open(AppInfo.repositoryURL)
    }
}
