#if canImport(AppKit)
import AppKit
import XCTest

final class SystemSymbolsTests: XCTestCase {
    func testAllToolbarAndMinimalHudSymbolsExist() {
        let symbolNames = [
            "photo.badge.plus",
            "square.on.square.intersection.dashed",
            "hourglass",
            "paintpalette",
            "paintpalette.fill",
            "1.magnifyingglass",
            "arrow.up.left.and.arrow.down.right",
            "square.stack",
            "square.stack.fill",
            "square.grid.2x2",
            "square.grid.2x2.fill",
            "link",
            "link.circle.fill",
            "eye",
            "eye.slash",
            "chevron.left",
            "chevron.right",
            "xmark",
        ]

        for name in symbolNames {
            XCTAssertNotNil(
                NSImage(systemSymbolName: name, accessibilityDescription: name),
                "Expected SF Symbol '\(name)' to exist on macOS"
            )
        }
    }
}
#endif
