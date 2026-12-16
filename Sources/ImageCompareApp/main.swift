import AppKit
import Foundation
import ImageCompareCore

switch CLIOptions.parse(arguments: CommandLine.arguments) {
case .showHelp(let text):
    print(text)
    exit(EXIT_SUCCESS)
case .showVersion(let text):
    print(text)
    exit(EXIT_SUCCESS)
case .error(let message):
    fputs("\(message)\n", stderr)
    exit(EXIT_FAILURE)
case .run(let options):
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = AppDelegate(startupOptions: options)
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
