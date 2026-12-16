import Foundation

public enum SyncMode: String, Equatable, Sendable {
    case relative
    case absolute
}

public struct StartupOptions: Equatable, Sendable {
    public var stack: Bool
    public var zoomPercent: Double?
    public var raw: Bool
    public var syncMode: SyncMode
    public var imagePaths: [String]

    public init(
        stack: Bool = false,
        zoomPercent: Double? = nil,
        raw: Bool = false,
        syncMode: SyncMode = .relative,
        imagePaths: [String] = []
    ) {
        self.stack = stack
        self.zoomPercent = zoomPercent
        self.raw = raw
        self.syncMode = syncMode
        self.imagePaths = imagePaths
    }
}

public enum CLIParseResult: Equatable, Sendable {
    case run(StartupOptions)
    case showHelp(String)
    case showVersion(String)
    case error(String)
}

public enum CLIOptions {
    private static let applePairedDebugFlags: Set<String> = [
        "-NSDocumentRevisionsDebugMode",
        "-ApplePersistenceIgnoreState",
        "-AppleLanguages",
        "-AppleLocale",
    ]

    public static var helpText: String {
        """
        Usage: ImageCompare [options] [images...]
        Image Compare
        \(AppInfo.repositoryURL.absoluteString)

        Options:
          -h, --help                 Displays help on commandline options.
          -v, --version              Displays version information.
          --stack                    Start in stacked view.
          --zoom <percent|fit>       Starting zoom: a percentage such as 100, or fit.
          --raw                      Start with raw rendering, ignoring color profiles.
          --sync <relative|absolute> How zoom and pan sync across different resolutions: relative or absolute.

        Arguments:
          images                     Images to open.
        """
    }

    public static var versionText: String {
        "Image Compare \(AppInfo.version)\n\(AppInfo.repositoryURL.absoluteString)"
    }

    public static func parse(arguments: [String]) -> CLIParseResult {
        let optionArgs = arguments.isEmpty ? ArraySlice<String>() : arguments.dropFirst()
        return parse(optionArguments: Array(optionArgs))
    }

    public static func parse(optionArguments: [String]) -> CLIParseResult {
        var options = StartupOptions()
        var index = 0
        var acceptOptions = true

        while index < optionArguments.count {
            let arg = optionArguments[index]

            if !acceptOptions {
                options.imagePaths.append(arg)
                index += 1
                continue
            }

            if arg == "--" {
                acceptOptions = false
                index += 1
                continue
            }

            // macOS LaunchServices passes -psn_0_xxxxx when launched from Finder/Dock.
            if arg.hasPrefix("-psn_") {
                index += 1
                continue
            }

            if applePairedDebugFlags.contains(arg) {
                index += 1
                if index < optionArguments.count && !optionArguments[index].hasPrefix("-") {
                    index += 1
                }
                continue
            }

            if arg == "-h" || arg == "--help" {
                return .showHelp(helpText)
            }

            if arg == "-v" || arg == "--version" {
                return .showVersion(versionText)
            }

            if arg == "--stack" {
                options.stack = true
                index += 1
                continue
            }

            if arg == "--raw" {
                options.raw = true
                index += 1
                continue
            }

            if arg == "--zoom" {
                index += 1
                guard index < optionArguments.count else {
                    return .error("Missing value for --zoom.")
                }
                switch parseZoomValue(optionArguments[index]) {
                case .success(let zoom):
                    options.zoomPercent = zoom
                case .failure(let err):
                    return .error(err.message)
                }
                index += 1
                continue
            }

            if arg.hasPrefix("--zoom=") {
                let value = String(arg.dropFirst("--zoom=".count))
                switch parseZoomValue(value) {
                case .success(let zoom):
                    options.zoomPercent = zoom
                case .failure(let err):
                    return .error(err.message)
                }
                index += 1
                continue
            }

            if arg == "--sync" {
                index += 1
                guard index < optionArguments.count else {
                    return .error("Missing value for --sync.")
                }
                switch parseSyncValue(optionArguments[index]) {
                case .success(let mode):
                    options.syncMode = mode
                case .failure(let err):
                    return .error(err.message)
                }
                index += 1
                continue
            }

            if arg.hasPrefix("--sync=") {
                let value = String(arg.dropFirst("--sync=".count))
                switch parseSyncValue(value) {
                case .success(let mode):
                    options.syncMode = mode
                case .failure(let err):
                    return .error(err.message)
                }
                index += 1
                continue
            }

            if arg.hasPrefix("-") && arg != "-" {
                return .error("Unknown option: \(arg)")
            }

            options.imagePaths.append(arg)
            index += 1
        }

        return .run(options)
    }

    private struct ParseMessageError: Error {
        let message: String
    }

    private static func parseZoomValue(_ value: String) -> Result<Double?, ParseMessageError> {
        if value == "fit" {
            return .success(nil)
        }
        guard let numeric = Double(value), numeric.isFinite, numeric > 0.0 else {
            return .failure(ParseMessageError(message: "Invalid --zoom value: \(value)"))
        }
        return .success(numeric)
    }

    private static func parseSyncValue(_ value: String) -> Result<SyncMode, ParseMessageError> {
        guard let mode = SyncMode(rawValue: value) else {
            return .failure(ParseMessageError(message: "Invalid --sync value: \(value)"))
        }
        return .success(mode)
    }
}
