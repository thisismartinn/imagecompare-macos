import AppKit
import ImageCompareCore

final class PanesGridView: NSView {
    private var paneViews: [UUID: ComparisonPaneView] = [:]
    private weak var controller: WorkspaceController?

    private let spacing: CGFloat = 3.0
    private let horizontalPadding: CGFloat = 2.0
    private let bottomPadding: CGFloat = 2.0

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    func update(controller: WorkspaceController, actions: ComparisonPaneActions) {
        self.controller = controller

        let activeIDs = Set(controller.panes.map(\.id))
        for (id, view) in paneViews where !activeIDs.contains(id) {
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
            let showStackBar = controller.overlayModeEnabled
                && pane.entry.isSource
                && controller.focusedEntryID == nil
                && isVisible
                && sourceStackItems.count > 1

            let model = ComparisonPaneView.DisplayModel(
                pane: pane,
                isActive: controller.activeEntryID == pane.id,
                isFocused: controller.focusedEntryID == pane.id,
                canMove: !controller.overlayModeEnabled,
                stackItems: showStackBar ? sourceStackItems : nil
            )
            paneView.update(with: model)
        }

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        guard let controller else {
            return
        }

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
