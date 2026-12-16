import ImageCompareCore
import XCTest

final class CLIOptionsTests: XCTestCase {
    func testDefaults() {
        let result = CLIOptions.parse(arguments: ["ImageCompare"])
        XCTAssertEqual(result, .run(StartupOptions()))
    }

    func testAllOptionsAndImages() {
        let result = CLIOptions.parse(arguments: [
            "ImageCompare",
            "--stack",
            "--zoom", "100",
            "--raw",
            "--sync", "absolute",
            "a.png",
            "b.jxl",
        ])
        XCTAssertEqual(
            result,
            .run(StartupOptions(
                stack: true,
                zoomPercent: 100.0,
                raw: true,
                syncMode: .absolute,
                imagePaths: ["a.png", "b.jxl"]
            ))
        )
    }

    func testEqualsSyntaxAndFitZoom() {
        let result = CLIOptions.parse(arguments: [
            "ImageCompare",
            "--zoom=fit",
            "--sync=relative",
            "photo.avif",
        ])
        XCTAssertEqual(
            result,
            .run(StartupOptions(
                stack: false,
                zoomPercent: nil,
                raw: false,
                syncMode: .relative,
                imagePaths: ["photo.avif"]
            ))
        )
    }

    func testInvalidZoomRejected() {
        for bad in ["0", "-50", "nan", "inf", "abc"] {
            let result = CLIOptions.parse(arguments: ["ImageCompare", "--zoom", bad])
            guard case .error = result else {
                return XCTFail("Expected error for --zoom \(bad), got \(result)")
            }
        }
    }

    func testInvalidSyncRejected() {
        let result = CLIOptions.parse(arguments: ["ImageCompare", "--sync", "weird"])
        guard case .error = result else {
            return XCTFail("Expected error for invalid --sync")
        }
    }

    func testHelpAndVersion() {
        if case .showHelp(let text) = CLIOptions.parse(arguments: ["ImageCompare", "--help"]) {
            XCTAssertTrue(text.contains("--stack"))
            XCTAssertTrue(text.contains("--zoom"))
        } else {
            XCTFail("Expected help output")
        }

        if case .showVersion(let text) = CLIOptions.parse(arguments: ["ImageCompare", "--version"]) {
            XCTAssertTrue(text.contains(AppInfo.version))
        } else {
            XCTFail("Expected version output")
        }
    }

    func testIgnoresMacOSLaunchServicesProcessSerialNumber() {
        let result = CLIOptions.parse(arguments: [
            "ImageCompare",
            "-psn_0_123456",
            "-NSDocumentRevisionsDebugMode", "YES",
            "--stack",
            "image.png",
        ])
        XCTAssertEqual(
            result,
            .run(StartupOptions(stack: true, imagePaths: ["image.png"]))
        )
    }

    func testDoubleDashStopsOptionParsing() {
        let result = CLIOptions.parse(arguments: [
            "ImageCompare",
            "--",
            "--not-an-option.png",
        ])
        XCTAssertEqual(
            result,
            .run(StartupOptions(imagePaths: ["--not-an-option.png"]))
        )
    }
}
