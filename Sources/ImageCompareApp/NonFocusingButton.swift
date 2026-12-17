import AppKit
import ImageCompareCore

final class NonFocusingButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
}
