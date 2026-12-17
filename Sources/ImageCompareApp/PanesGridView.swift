import AppKit
import ImageCompareCore

final class PanesGridView: NSView {
    private var paneViews: [UUID: ComparisonPaneView] = [:]
    private weak var controller: WorkspaceController?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(controller: WorkspaceController, actions: ComparisonPaneActions) {
        self.controller = controller

        layer?.backgroundColor = controller.chromeHidden ? NSColor.black.cgColor : NSColor.clear.cgColor

        let activeIDs = Set(controller.panes.map(\.id))
        for (id, view) in paneViews where !activeIDs.contains(id) {
            view.releaseGPUContents()
            view.removeFromSuperview()
            paneViews.removeValue(forKey: id)
        }

        let sourceStackItems = controller.sourcePanes.map { sourcePane in
            ComparisonPaneView.DisplayModel.StackItem(
                id: sourcePane.id,
                title: sourcePane.entry.title,
                isCurrent: sourcePane.id == controller.activeEntryID
            )
        }

        for pane in controller.panes {
            let paneView: ComparisonPaneView
            if let existing = paneViews[pane.id] {
                paneView = existing
            } else {
                let created = ComparisonPaneView(entryID: pane.id, actions: actions)
                paneViews[pane.id] = created
                addSubview(created)
                paneView = created
            }

            let isVisible = controller.isPaneVisible(pane.id)
            if !isVisible {
                paneView.releaseGPUContents()
                continue
            }

            let showStackBar = !controller.chromeHidden
                && controller.overlayModeEnabled
                && pane.entry.isSource
                && controller.focusedEntryID == nil
                && sourceStackItems.count > 1

            let model = ComparisonPaneView.DisplayModel(
                pane: pane,
                isActive: controller.activeEntryID == pane.id,
                isFocused: controller.focusedEntryID == pane.id,
                canMove: !controller.overlayModeEnabled,
                chromeHidden: controller.chromeHidden,
                stackItems: showStackBar ? sourceStackItems : nil
            )
            paneView.update(with: model)
        }

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func updateViewports(controller: WorkspaceController) {
        self.controller = controller
        for pane in controller.panes where controller.isPaneVisible(pane.id) {
            paneViews[pane.id]?.updateViewport(
                pane.viewport,
                isFullResolution: pane.entry.isFullResolutionLoaded
            )
        }
    }

    override func layout() {
        super.layout()
        guard let controller else {
            return
        }

        let spacing: CGFloat = controller.chromeHidden ? 1.0 : 3.0
        let horizontalPadding: CGFloat = controller.chromeHidden ? 0.0 : 2.0
        let bottomPadding: CGFloat = controller.chromeHidden ? 0.0 : 2.0

        let dims = controller.gridDimensions()
        let cols = max(1, dims.columns)
        let rows = max(1, dims.rows)

        let availableWidth = max(0, bounds.width - horizontalPadding * 2)
        let availableHeight = max(0, bounds.height - bottomPadding)

        let cellWidth = max(0, (availableWidth - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        let cellHeight = max(0, (availableHeight - CGFloat(rows - 1) * spacing) / CGFloat(rows))

        let singleSlotFrame = CGRect(
            x: horizontalPadding,
            y: 0,
            width: cellWidth,
            height: cellHeight
        )

        var visibleIndex = 0
        for pane in controller.panes {
            guard let paneView = paneViews[pane.id] else { continue }
            if controller.isPaneVisible(pane.id) {
                let row = visibleIndex / cols
                let col = visibleIndex % cols
                let x = horizontalPadding + CGFloat(col) * (cellWidth + spacing)
                let y = CGFloat(row) * (cellHeight + spacing)
                paneView.isHidden = false
                paneView.frame = CGRect(x: x, y: y, width: cellWidth, height: cellHeight)
                visibleIndex += 1
            } else {
                paneView.isHidden = true
                // Keep hidden stack panes sized to the stack slot so relative zoom math stays accurate.
                if controller.overlayModeEnabled && controller.focusedEntryID == nil && pane.entry.isSource {
                    paneView.frame = singleSlotFrame
                }
            }
        }
    }
}
