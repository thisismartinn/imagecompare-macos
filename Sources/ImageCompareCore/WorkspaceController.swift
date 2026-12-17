import CoreGraphics
import Foundation

public final class WorkspaceController {
    public static let maxEntries = 12
    public static let defaultMaxFullResMemoryBytes = 256 * 1024 * 1024

    public private(set) var panes: [PaneState] = []
    public private(set) var applyColorProfile: Bool = true
    public private(set) var overlayModeEnabled: Bool = false
    public private(set) var activeOverlaySourceIndex: Int = 0
    public private(set) var activeEntryID: UUID?
    public private(set) var focusedEntryID: UUID?
    public private(set) var matchZoomEnabled: Bool = true
    public private(set) var sharedBestFitActive: Bool = true
    public private(set) var lastSyncSourceID: UUID?
    public private(set) var heatmapInProgress: Bool = false
    public private(set) var chromeHidden: Bool = false

    private var pendingStartupZoomPercent: Double?
    private var pendingDeferredNotification = false
    private var accessCounter: UInt64 = 0
    private let maxFullResMemoryBytes: Int
    private let automaticallyDecodeImages: Bool
    private let decodeQueue = DispatchQueue(
        label: "io.github.gimletlove.imagecompare.decode",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let decodeSemaphore: DispatchSemaphore
    private let generationLock = NSLock()
    private var activeGenerations: [UUID: UInt64] = [:]
    private let comparisonRunner = ImageComparisonRunner()

    public var onStateChanged: (() -> Void)?
    public var onViewportsChanged: (() -> Void)?
    public var onRequestImageDecode: ((UUID, URL, Bool, Int, UInt64) -> Void)?
    public var onWarning: ((String) -> Void)?

    public init(
        automaticallyDecodeImages: Bool = true,
        maxFullResMemoryBytes: Int = WorkspaceController.defaultMaxFullResMemoryBytes
    ) {
        self.automaticallyDecodeImages = automaticallyDecodeImages
        self.maxFullResMemoryBytes = max(0, maxFullResMemoryBytes)
        let concurrency = min(max(ProcessInfo.processInfo.activeProcessorCount / 2, 2), 4)
        self.decodeSemaphore = DispatchSemaphore(value: concurrency)
    }

    deinit {
        comparisonRunner.cancel()
    }

    // MARK: - LOD Policy

    public static func targetDecodeMaxPixels(for pixelSize: PixelSize, zoomFactor: Double, isVisible: Bool) -> Int {
        let nativeMax = max(pixelSize.width, pixelSize.height)
        guard nativeMax > 0 else {
            return 0
        }
        if !isVisible {
            return min(nativeMax, 1024)
        }
        let displayedMax = Int(ceil(Double(nativeMax) * max(zoomFactor, 0.01)))
        if displayedMax <= 1024 {
            return min(nativeMax, 1024)
        } else if displayedMax <= 2048 {
            return min(nativeMax, 2048)
        } else {
            return nativeMax
        }
    }

    // MARK: - Derived Properties

    public var sourcePanes: [PaneState] {
        panes.filter { $0.entry.isSource }
    }

    public var unlockedPanes: [PaneState] {
        panes.filter { !$0.isSynchronizationLocked }
    }

    public var canBestFitAction: Bool {
        !panes.isEmpty
    }

    public var canOverlayAction: Bool {
        sourcePanes.count > 1
    }

    public var unlockedPanesShareResolution: Bool {
        let sizes = unlockedPanes.map { $0.viewport.imagePixelSize }
        guard sizes.count > 1, !sizes[0].isEmpty else {
            return false
        }
        return sizes.allSatisfy { $0 == sizes[0] }
    }

    public var canMatchZoomAction: Bool {
        unlockedPanes.count > 1 && !unlockedPanesShareResolution
    }

    public var canBuildHeatmap: Bool {
        panes.count == 2
            && panes[0].entry.isSource
            && panes[1].entry.isSource
            && panes[0].entry.pixelSize == panes[1].entry.pixelSize
    }

    public var layoutPaneCount: Int {
        if focusedEntryID != nil {
            return panes.isEmpty ? 0 : 1
        }
        let sourceCount = sourcePanes.count
        if !overlayModeEnabled || sourceCount <= 1 {
            return panes.count
        }
        return panes.count - sourceCount + 1
    }

    public func gridDimensions() -> (columns: Int, rows: Int) {
        let count = layoutPaneCount
        let columns: Int
        if count <= 1 {
            columns = 1
        } else if count == 3 {
            columns = 3
        } else {
            columns = Int(ceil(sqrt(Double(count))))
        }
        let rows = count == 0 ? 1 : Int(ceil(Double(count) / Double(columns)))
        return (columns, rows)
    }

    public var activePane: PaneState? {
        guard let activeEntryID else { return nil }
        return pane(for: activeEntryID)
    }

    public var activeZoomReadout: String {
        let zoom = activePane?.viewport.zoomFactor ?? 1.0
        return "\(Int((zoom * 100.0).rounded()))%"
    }

    public var isActivePaneAtBestFit: Bool {
        guard let pane = activePane else { return false }
        let currentZoom = pane.viewport.zoomFactor
        let bestFit = pane.viewport.bestFitZoom()
        return bestFit > 0.0 && abs(currentZoom - bestFit) <= max(0.001, bestFit * 0.01)
    }

    public var totalFullResMemoryBytes: Int {
        panes.reduce(0) { $0 + $1.entry.estimatedFullResBytes }
    }

    public func pane(for entryID: UUID) -> PaneState? {
        panes.first { $0.id == entryID }
    }

    public func isPaneVisible(_ entryID: UUID) -> Bool {
        if let focusedEntryID {
            return entryID == focusedEntryID
        }
        guard let pane = pane(for: entryID) else {
            return false
        }
        let sources = sourcePanes
        if !overlayModeEnabled || !pane.entry.isSource || sources.count <= 1 {
            return true
        }
        guard let ordinal = sources.firstIndex(where: { $0.id == entryID }) else {
            return false
        }
        return ordinal == activeOverlaySourceIndex
    }

    // MARK: - Chrome Toggle

    public func toggleChromeHidden() {
        setChromeHidden(!chromeHidden)
    }

    public func setChromeHidden(_ hidden: Bool) {
        guard chromeHidden != hidden else {
            return
        }
        chromeHidden = hidden
        notifyStateChanged()
    }

    // MARK: - Startup & Importing

    public func applyStartupOptions(_ options: StartupOptions) {
        applyColorProfile = !options.raw
        matchZoomEnabled = (options.syncMode == .relative)

        let urls = options.imagePaths.compactMap { ImageSource.normalizedInputURL(for: $0) }
        if !urls.isEmpty {
            _ = importImageURLs(urls)
        }

        if options.stack && sourcePanes.count > 1 {
            toggleOverlayMode()
        }

        if let zoomPercent = options.zoomPercent, !panes.isEmpty {
            pendingStartupZoomPercent = zoomPercent
            _ = applyPendingStartupZoomIfReady(notify: false)
        }

        notifyStateChanged()
    }

    @discardableResult
    public func importImagePaths(_ paths: [String]) -> [UUID] {
        let urls = paths.compactMap { ImageSource.normalizedInputURL(for: $0) }
        return importImageURLs(urls)
    }

    @discardableResult
    public func importImageURLs(_ urls: [URL]) -> [UUID] {
        var existingCanonical = Set(panes.compactMap { $0.entry.canonicalSourceURL })
        var addedIDs: [UUID] = []
        let previousCanMatchZoom = canMatchZoomAction

        for rawURL in urls {
            if panes.count >= Self.maxEntries {
                break
            }

            let normalizedURL = rawURL.standardizedFileURL
            let canonicalURL = ImageSource.canonicalURL(for: normalizedURL)
            if existingCanonical.contains(canonicalURL) {
                continue
            }

            do {
                let pixelSize = try ImageSource.probeImageSize(at: canonicalURL)
                let fileSize = Int64((try? canonicalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                let entry = WorkspaceEntry.makeSource(
                    url: normalizedURL,
                    canonicalURL: canonicalURL,
                    pixelSize: pixelSize,
                    fileSizeBytes: fileSize
                )
                accessCounter &+= 1
                panes.append(PaneState(entry: entry, lastAccessOrder: accessCounter))
                recordGeneration(entry.loadGeneration, for: entry.id)
                existingCanonical.insert(canonicalURL)
                clearExistingHeatmap(notify: false)
                addedIDs.append(entry.id)
            } catch {
                onWarning?(error.localizedDescription)
            }
        }

        guard !addedIDs.isEmpty else {
            return []
        }

        sharedBestFitActive = true
        refreshBestFit(notify: false)
        normalizeOverlaySelectionAfterSourceCountChange()
        validateActiveEntry()

        if !previousCanMatchZoom && canMatchZoomAction && matchZoomEnabled {
            syncCurrentViewNow(notify: false)
        }

        notifyStateChanged()

        // Dispatch visible panes first, then hidden panes, each at the appropriate LOD bucket.
        let addedSet = Set(addedIDs)
        var visibleRequests: [(Int, UUID, URL, Int, UInt64)] = []
        var hiddenRequests: [(Int, UUID, URL, Int, UInt64)] = []

        for idx in panes.indices where addedSet.contains(panes[idx].id) {
            guard case .source(_, let canonicalURL, _, _, _, _) = panes[idx].entry.kind else { continue }
            let targetMax = desiredDecodeMaxPixels(for: idx)
            panes[idx].inFlightDecodeMaxPixels = targetMax
            let tuple = (idx, panes[idx].id, canonicalURL, targetMax, panes[idx].entry.loadGeneration)
            if isPaneVisible(panes[idx].id) {
                visibleRequests.append(tuple)
            } else {
                hiddenRequests.append(tuple)
            }
        }

        for (_, id, url, targetMax, gen) in visibleRequests + hiddenRequests {
            dispatchDecode(entryID: id, url: url, maxPixelSize: targetMax, generation: gen)
        }

        return addedIDs
    }

    public func setDecodedImage(
        _ image: CGImage,
        for entryID: UUID,
        generation: UInt64,
        requestedMaxPixels: Int? = nil
    ) {
        guard let idx = index(for: entryID) else {
            return
        }
        guard panes[idx].entry.loadGeneration == generation,
              case .source(let url, let canonicalURL, let pixelSize, let existingPreview, let existingFull, let existingMax) = panes[idx].entry.kind else {
            return
        }

        let nativeMax = max(pixelSize.width, pixelSize.height)
        let actualMax = max(image.width, image.height)
        let isFull = (requestedMaxPixels.map { $0 >= nativeMax } ?? false) || actualMax >= nativeMax

        var nextPreview = existingPreview
        var nextFull = existingFull

        if isFull {
            nextFull = image
            if nextPreview == nil && nativeMax > 1024 {
                nextPreview = ImageSource.makeDownscaledPreview(from: image, maxPixelSize: 1024)
            }
        } else {
            if let existingPreview {
                let existingPreviewMax = max(existingPreview.width, existingPreview.height)
                if actualMax >= existingPreviewMax {
                    nextPreview = image
                }
            } else {
                nextPreview = image
            }
        }

        let newMax = max(
            existingMax,
            nextFull.map { max($0.width, $0.height) } ?? 0,
            nextPreview.map { max($0.width, $0.height) } ?? 0
        )

        panes[idx].entry.kind = .source(
            url: url,
            canonicalURL: canonicalURL,
            pixelSize: pixelSize,
            previewImage: nextPreview,
            fullResImage: nextFull,
            decodedMaxPixelSize: newMax
        )
        panes[idx].inFlightDecodeMaxPixels = 0
        accessCounter &+= 1
        panes[idx].lastAccessOrder = accessCounter

        evictFullResIfNeeded(excluding: isPaneVisible(entryID) ? entryID : nil)
        notifyStateChanged()
    }

    // MARK: - Entry Management

    @discardableResult
    public func removeEntry(id entryID: UUID) -> Bool {
        guard let idx = index(for: entryID) else {
            return false
        }
        let wasSource = panes[idx].entry.isSource
        let previousCanMatchZoom = canMatchZoomAction

        panes.remove(at: idx)
        removeGeneration(for: entryID)
        if wasSource {
            clearExistingHeatmap(notify: false)
        }

        if activeEntryID == entryID {
            activeEntryID = nil
        }
        if focusedEntryID == entryID {
            focusedEntryID = nil
        }
        if lastSyncSourceID == entryID {
            lastSyncSourceID = nil
        }

        normalizeOverlaySelectionAfterSourceCountChange()
        validateActiveEntry()

        if !panes.isEmpty && sharedBestFitActive {
            refreshBestFit(notify: false)
        }
        if !previousCanMatchZoom && canMatchZoomAction && matchZoomEnabled {
            syncCurrentViewNow(notify: false)
        }

        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
        return true
    }

    @discardableResult
    public func removeActiveEntry() -> Bool {
        validateActiveEntry()
        guard let activeEntryID else {
            return false
        }
        return removeEntry(id: activeEntryID)
    }

    @discardableResult
    public func moveEntry(id entryID: UUID, direction: Int) -> Bool {
        guard !overlayModeEnabled, direction != 0, let from = index(for: entryID) else {
            return false
        }
        let step = direction < 0 ? -1 : 1
        let to = min(max(from + step, 0), panes.count - 1)
        guard from != to else {
            return false
        }

        let moved = panes.remove(at: from)
        panes.insert(moved, at: to)
        activeEntryID = entryID
        validateActiveEntry()
        notifyStateChanged()
        return true
    }

    @discardableResult
    public func moveActiveEntry(direction: Int) -> Bool {
        validateActiveEntry()
        guard let activeEntryID else {
            return false
        }
        return moveEntry(id: activeEntryID, direction: direction)
    }

    // MARK: - Selection, Stack, Focus, Color, Heatmap

    public func activateEntry(id entryID: UUID) {
        guard let idx = index(for: entryID) else {
            return
        }
        activeEntryID = entryID
        accessCounter &+= 1
        panes[idx].lastAccessOrder = accessCounter
        if overlayModeEnabled && panes[idx].entry.isSource,
           let ordinal = sourceOrdinal(for: entryID) {
            activeOverlaySourceIndex = ordinal
        }
        evictFullResIfNeeded(excluding: entryID)
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func stepImage(step: Int) {
        guard focusedEntryID == nil, !panes.isEmpty else {
            return
        }
        if overlayModeEnabled {
            let sources = sourcePanes
            guard !sources.isEmpty else { return }
            activeOverlaySourceIndex = ((activeOverlaySourceIndex + step) % sources.count + sources.count) % sources.count
            let nextID = sources[activeOverlaySourceIndex].id
            activeEntryID = nextID
            if let idx = index(for: nextID) {
                accessCounter &+= 1
                panes[idx].lastAccessOrder = accessCounter
            }
            evictFullResIfNeeded(excluding: nextID)
            ensureDecodeQualityForVisiblePanes()
            notifyStateChanged()
            return
        }

        validateActiveEntry()
        guard let activeEntryID, let currentIdx = index(for: activeEntryID) else {
            return
        }
        let nextIdx = ((currentIdx + step) % panes.count + panes.count) % panes.count
        activateEntry(id: panes[nextIdx].id)
    }

    public func toggleOverlayMode() {
        guard canOverlayAction || overlayModeEnabled else {
            return
        }
        overlayModeEnabled.toggle()
        if overlayModeEnabled {
            if let activeEntryID,
               let active = pane(for: activeEntryID),
               active.entry.isSource,
               let ordinal = sourceOrdinal(for: activeEntryID) {
                activeOverlaySourceIndex = ordinal
            } else {
                normalizeOverlaySelection()
                let sources = sourcePanes
                if sources.indices.contains(activeOverlaySourceIndex) {
                    activeEntryID = sources[activeOverlaySourceIndex].id
                }
            }
        } else {
            normalizeOverlaySelection()
        }
        validateActiveEntry()
        evictFullResIfNeeded(excluding: activeEntryID)
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func toggleFocusActivePane() {
        validateActiveEntry()
        guard let activeEntryID else {
            return
        }
        focusedEntryID = (focusedEntryID == activeEntryID) ? nil : activeEntryID
        evictFullResIfNeeded(excluding: activeEntryID)
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func toggleFocus(entryID: UUID) {
        guard let idx = index(for: entryID) else {
            return
        }
        activeEntryID = entryID
        accessCounter &+= 1
        panes[idx].lastAccessOrder = accessCounter
        if overlayModeEnabled && panes[idx].entry.isSource,
           let ordinal = sourceOrdinal(for: entryID) {
            activeOverlaySourceIndex = ordinal
        }
        focusedEntryID = (focusedEntryID == entryID) ? nil : entryID
        evictFullResIfNeeded(excluding: entryID)
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func clearFocus() {
        guard focusedEntryID != nil else {
            return
        }
        focusedEntryID = nil
        validateActiveEntry()
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func toggleColorMode() {
        clearExistingHeatmap(notify: false)
        applyColorProfile.toggle()

        var requests: [(UUID, URL, Int, UInt64)] = []
        for idx in panes.indices {
            if case .source(let url, let canonicalURL, let pixelSize, _, _, _) = panes[idx].entry.kind {
                panes[idx].entry.loadGeneration &+= 1
                panes[idx].entry.kind = .source(
                    url: url,
                    canonicalURL: canonicalURL,
                    pixelSize: pixelSize,
                    previewImage: nil,
                    fullResImage: nil,
                    decodedMaxPixelSize: 0
                )
                let targetMax = desiredDecodeMaxPixels(for: idx)
                panes[idx].inFlightDecodeMaxPixels = targetMax
                recordGeneration(panes[idx].entry.loadGeneration, for: panes[idx].id)
                requests.append((panes[idx].id, canonicalURL, targetMax, panes[idx].entry.loadGeneration))
            }
        }

        notifyStateChanged()
        for (entryID, canonicalURL, targetMax, generation) in requests {
            dispatchDecode(entryID: entryID, url: canonicalURL, maxPixelSize: targetMax, generation: generation)
        }
    }

    public func buildHeatmap() {
        guard !heatmapInProgress, canBuildHeatmap,
              let firstURL = panes[0].entry.canonicalSourceURL ?? panes[0].entry.sourceURL,
              let secondURL = panes[1].entry.canonicalSourceURL ?? panes[1].entry.sourceURL else {
            return
        }

        let firstInput = ImageComparisonRunner.ComparisonInput(
            fullResImage: panes[0].entry.fullResImage,
            sourceURL: firstURL,
            applyColorProfile: applyColorProfile
        )
        let secondInput = ImageComparisonRunner.ComparisonInput(
            fullResImage: panes[1].entry.fullResImage,
            sourceURL: secondURL,
            applyColorProfile: applyColorProfile
        )

        heatmapInProgress = true
        notifyStateChanged()

        comparisonRunner.start(first: firstInput, second: secondInput) { [weak self] result in
            guard let self else { return }
            self.heatmapInProgress = false
            switch result {
            case .success(let comparison):
                let heatmapEntry = WorkspaceEntry.makeHeatmap(image: comparison.heatmap, ssim: comparison.ssim)
                var heatmapPane = PaneState(entry: heatmapEntry)
                if let sample = self.panes.first?.viewport {
                    heatmapPane.viewport.viewportPointSize = sample.viewportPointSize
                    heatmapPane.viewport.backingScaleFactor = sample.backingScaleFactor
                }
                self.panes.append(heatmapPane)
                if self.sharedBestFitActive {
                    self.refreshBestFit(notify: false)
                } else if let sourceID = self.activeSyncPaneID(excluding: heatmapPane.id),
                          let sourceIdx = self.index(for: sourceID),
                          let targetIdx = self.index(for: heatmapPane.id) {
                    self.setPaneFromSource(
                        sourceIndex: sourceIdx,
                        targetIndex: targetIdx,
                        zoomFactor: self.panes[sourceIdx].viewport.zoomFactor,
                        imageCenter: self.panes[sourceIdx].viewport.imageCenter
                    )
                }
                self.validateActiveEntry()
                self.notifyStateChanged()
            case .failure(let error):
                if case ImageComparisonError.cancelled = error {
                    self.notifyStateChanged()
                    return
                }
                self.onWarning?(error.localizedDescription)
                self.notifyStateChanged()
            }
        }
    }

    // MARK: - Sync, Lock, Zoom & Pan

    public func toggleLock(entryID: UUID) {
        guard let idx = index(for: entryID) else {
            return
        }
        let previousCanMatchZoom = canMatchZoomAction

        if !panes[idx].isSynchronizationLocked {
            panes[idx].localBestFitActive = sharedBestFitActive
            panes[idx].isSynchronizationLocked = true
        } else {
            let syncSourceID = activeSyncPaneID(excluding: entryID)
            if let syncSourceID, let sourceIdx = index(for: syncSourceID) {
                if sharedBestFitActive {
                    panes[idx].viewport.setBestFit()
                } else {
                    setPaneFromSource(
                        sourceIndex: sourceIdx,
                        targetIndex: idx,
                        zoomFactor: panes[sourceIdx].viewport.zoomFactor,
                        imageCenter: panes[sourceIdx].viewport.imageCenter
                    )
                }
                lastSyncSourceID = syncSourceID
            } else {
                sharedBestFitActive = panes[idx].localBestFitActive
                lastSyncSourceID = entryID
            }
            panes[idx].isSynchronizationLocked = false
            panes[idx].localBestFitActive = false
        }

        if !previousCanMatchZoom && canMatchZoomAction && matchZoomEnabled {
            syncCurrentViewNow(notify: false)
        }
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func toggleLockActivePane() {
        validateActiveEntry()
        guard let activeEntryID else {
            return
        }
        toggleLock(entryID: activeEntryID)
    }

    public func toggleMatchZoom() {
        matchZoomEnabled.toggle()
        syncCurrentViewNow(notify: false)
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func toggleZoomFit() {
        validateActiveEntry()
        guard let targetID = activeEntryID ?? activeSyncPaneID(),
              let idx = index(for: targetID) else {
            return
        }

        let currentZoom = panes[idx].viewport.zoomFactor
        let bestFit = panes[idx].viewport.bestFitZoom()
        if bestFit > 0.0 && abs(currentZoom - bestFit) <= max(0.001, bestFit * 0.01) {
            setZoom(for: targetID, zoomFactor: 1.0)
        } else {
            setBestFit(from: targetID)
        }
    }

    public func setZoom(for paneID: UUID, zoomFactor: Double) {
        setZoom(for: paneID, zoomFactor: zoomFactor, notify: true)
    }

    private func setZoom(for paneID: UUID, zoomFactor: Double, notify: Bool) {
        guard let idx = index(for: paneID) else {
            return
        }

        if panes[idx].isSynchronizationLocked {
            panes[idx].viewport.setZoomFactor(zoomFactor)
            panes[idx].localBestFitActive = false
            ensureDecodeQualityForVisiblePanes()
            if notify { notifyStateChanged() }
            return
        }

        if matchZoomEnabled {
            panes[idx].viewport.setZoomFactor(zoomFactor)
            updateSharedFromPane(sourceID: paneID)
            ensureDecodeQualityForVisiblePanes()
            if notify { notifyStateChanged() }
            return
        }

        sharedBestFitActive = false
        for i in panes.indices where !panes[i].isSynchronizationLocked {
            panes[i].viewport.setZoomFactor(zoomFactor)
        }
        lastSyncSourceID = paneID
        ensureDecodeQualityForVisiblePanes()
        if notify { notifyStateChanged() }
    }

    public func setBestFit(from paneID: UUID) {
        guard let idx = index(for: paneID) else {
            return
        }

        if panes[idx].isSynchronizationLocked {
            panes[idx].viewport.setBestFit()
            panes[idx].localBestFitActive = true
            ensureDecodeQualityForVisiblePanes()
            notifyStateChanged()
            return
        }

        sharedBestFitActive = true
        for i in panes.indices where !panes[i].isSynchronizationLocked {
            panes[i].viewport.setBestFit()
        }
        lastSyncSourceID = paneID
        ensureDecodeQualityForVisiblePanes()
        notifyStateChanged()
    }

    public func handleUserZoom(paneID: UUID, viewportPoint: CGPoint, multiplier: Double) {
        guard let idx = index(for: paneID) else {
            return
        }
        let previousActiveID = activeEntryID
        let previousOverlayIndex = activeOverlaySourceIndex

        if activeEntryID != paneID {
            activeEntryID = paneID
            accessCounter &+= 1
            panes[idx].lastAccessOrder = accessCounter
            if overlayModeEnabled && panes[idx].entry.isSource, let ordinal = sourceOrdinal(for: paneID) {
                activeOverlaySourceIndex = ordinal
            }
        }

        let changed = panes[idx].viewport.zoomAt(viewportPoint: viewportPoint, multiplier: multiplier)
        if changed {
            if panes[idx].isSynchronizationLocked {
                panes[idx].localBestFitActive = false
            } else {
                updateSharedFromPane(sourceID: paneID)
            }
            ensureDecodeQualityForVisiblePanes()
        }

        if activeEntryID != previousActiveID || activeOverlaySourceIndex != previousOverlayIndex {
            notifyStateChanged()
        } else if changed {
            notifyViewportsChanged()
        }
    }

    public func handleUserPan(paneID: UUID, viewportDelta: CGPoint) {
        guard let idx = index(for: paneID) else {
            return
        }
        let previousActiveID = activeEntryID
        let previousOverlayIndex = activeOverlaySourceIndex

        if activeEntryID != paneID {
            activeEntryID = paneID
            accessCounter &+= 1
            panes[idx].lastAccessOrder = accessCounter
            if overlayModeEnabled && panes[idx].entry.isSource, let ordinal = sourceOrdinal(for: paneID) {
                activeOverlaySourceIndex = ordinal
            }
        }

        let changed = panes[idx].viewport.panBy(viewportDelta: viewportDelta)
        if changed {
            if panes[idx].isSynchronizationLocked {
                panes[idx].localBestFitActive = false
            } else {
                updateSharedFromPane(sourceID: paneID)
            }
        }

        if activeEntryID != previousActiveID || activeOverlaySourceIndex != previousOverlayIndex {
            notifyStateChanged()
        } else if changed {
            notifyViewportsChanged()
        }
    }

    public func updateViewportGeometry(paneID: UUID, pointSize: CGSize, backingScaleFactor: CGFloat) {
        guard let idx = index(for: paneID) else {
            return
        }

        let previousSize = panes[idx].viewport.viewportPointSize
        let previousScale = panes[idx].viewport.backingScaleFactor
        let hadPendingZoom = (pendingStartupZoomPercent != nil)
        panes[idx].viewport.updateViewportGeometry(pointSize: pointSize, backingScaleFactor: backingScaleFactor)

        let bestFitApplies = panes[idx].isSynchronizationLocked
            ? panes[idx].localBestFitActive
            : sharedBestFitActive

        if bestFitApplies {
            panes[idx].viewport.setBestFit()
        }

        if let sourceID = activeSyncPaneID(), sharedBestFitActive {
            lastSyncSourceID = sourceID
        }

        let zoomChanged = applyPendingStartupZoomIfReady(notify: false)
        ensureDecodeQualityForVisiblePanes()

        if previousSize != pointSize || previousScale != backingScaleFactor || (hadPendingZoom && zoomChanged) {
            scheduleDeferredStateChanged()
        }
    }

    public func refreshBestFit() {
        refreshBestFit(notify: true)
    }

    // MARK: - Private Helpers

    private func index(for entryID: UUID) -> Int? {
        panes.firstIndex { $0.id == entryID }
    }

    private func sourceOrdinal(for entryID: UUID) -> Int? {
        sourcePanes.firstIndex { $0.id == entryID }
    }

    private func firstVisiblePaneID() -> UUID? {
        panes.first(where: { isPaneVisible($0.id) })?.id ?? panes.first?.id
    }

    private func activeSyncPaneID(excluding excludedID: UUID? = nil) -> UUID? {
        if let lastSyncSourceID,
           lastSyncSourceID != excludedID,
           let lastPane = pane(for: lastSyncSourceID),
           isPaneVisible(lastSyncSourceID),
           !lastPane.isSynchronizationLocked {
            return lastSyncSourceID
        }
        let candidates = unlockedPanes.filter { $0.id != excludedID }
        return candidates.first(where: { isPaneVisible($0.id) })?.id ?? candidates.first?.id
    }

    private func validateActiveEntry() {
        if let focusedEntryID, pane(for: focusedEntryID) == nil {
            self.focusedEntryID = nil
        }
        if let activeEntryID, pane(for: activeEntryID) != nil {
            return
        }
        activeEntryID = firstVisiblePaneID()
    }

    private func normalizeOverlaySelection() {
        let sourceCount = max(1, sourcePanes.count)
        activeOverlaySourceIndex = ((activeOverlaySourceIndex % sourceCount) + sourceCount) % sourceCount
    }

    private func normalizeOverlaySelectionAfterSourceCountChange() {
        if overlayModeEnabled && sourcePanes.count <= 1 {
            overlayModeEnabled = false
        }
        if let activeEntryID, let ordinal = sourceOrdinal(for: activeEntryID) {
            activeOverlaySourceIndex = ordinal
        }
        normalizeOverlaySelection()
    }

    private func setPaneFromSource(
        sourceIndex: Int,
        targetIndex: Int,
        zoomFactor: Double,
        imageCenter: CGPoint
    ) {
        var targetZoom = zoomFactor
        var targetCenter = imageCenter

        if matchZoomEnabled {
            let sourceBestFit = panes[sourceIndex].viewport.bestFitZoom()
            let targetBestFit = panes[targetIndex].viewport.bestFitZoom()
            if sourceBestFit > 0.0 {
                targetZoom = zoomFactor / sourceBestFit * targetBestFit
            }
            let from = panes[sourceIndex].viewport.imagePixelSize
            let to = panes[targetIndex].viewport.imagePixelSize
            if !from.isEmpty && !to.isEmpty {
                targetCenter = CGPoint(
                    x: Double(imageCenter.x) / Double(from.width) * Double(to.width),
                    y: Double(imageCenter.y) / Double(from.height) * Double(to.height)
                )
            }
        }

        panes[targetIndex].viewport.setZoomFactor(targetZoom)
        panes[targetIndex].viewport.setImageCenter(targetCenter)
    }

    private func updateSharedFromPane(sourceID: UUID) {
        guard let sourceIdx = index(for: sourceID),
              !panes[sourceIdx].isSynchronizationLocked else {
            return
        }

        sharedBestFitActive = false
        lastSyncSourceID = sourceID
        let sourceZoom = panes[sourceIdx].viewport.zoomFactor
        let sourceCenter = panes[sourceIdx].viewport.imageCenter

        for idx in panes.indices where idx != sourceIdx && !panes[idx].isSynchronizationLocked {
            setPaneFromSource(
                sourceIndex: sourceIdx,
                targetIndex: idx,
                zoomFactor: sourceZoom,
                imageCenter: sourceCenter
            )
        }
    }

    private func syncCurrentViewNow(notify: Bool) {
        if sharedBestFitActive {
            refreshBestFit(notify: notify)
            return
        }
        if let sourceID = activeSyncPaneID() {
            updateSharedFromPane(sourceID: sourceID)
            if notify {
                notifyStateChanged()
            }
        }
    }

    private func refreshBestFit(notify: Bool) {
        for idx in panes.indices {
            let shouldFit = panes[idx].isSynchronizationLocked
                ? panes[idx].localBestFitActive
                : sharedBestFitActive
            if shouldFit {
                panes[idx].viewport.setBestFit()
            }
        }
        if let sourceID = activeSyncPaneID(), sharedBestFitActive {
            lastSyncSourceID = sourceID
        }
        if notify {
            notifyStateChanged()
        }
    }

    private func clearExistingHeatmap(notify: Bool) {
        var removed = false
        if let heatmapIndex = panes.firstIndex(where: { $0.entry.isHeatmap }) {
            let removedID = panes[heatmapIndex].id
            panes.remove(at: heatmapIndex)
            if activeEntryID == removedID { activeEntryID = nil }
            if focusedEntryID == removedID { focusedEntryID = nil }
            if lastSyncSourceID == removedID { lastSyncSourceID = nil }
            removed = true
        }
        comparisonRunner.cancel()
        if heatmapInProgress {
            heatmapInProgress = false
            removed = true
        }
        if removed {
            validateActiveEntry()
            if notify {
                notifyStateChanged()
            }
        }
    }

    @discardableResult
    private func applyPendingStartupZoomIfReady(notify: Bool) -> Bool {
        guard let zoomPercent = pendingStartupZoomPercent else {
            return false
        }
        let visiblePanes = panes.filter { isPaneVisible($0.id) }
        guard !visiblePanes.isEmpty,
              visiblePanes.allSatisfy({ $0.viewport.viewportPointSize.width > 0 && $0.viewport.viewportPointSize.height > 0 }) else {
            return false
        }
        pendingStartupZoomPercent = nil
        validateActiveEntry()
        if let targetID = activeEntryID ?? firstVisiblePaneID() {
            setZoom(for: targetID, zoomFactor: zoomPercent / 100.0, notify: notify)
            return true
        }
        return false
    }

    private func desiredDecodeMaxPixels(for index: Int) -> Int {
        let pane = panes[index]
        let nativeMax = max(pane.entry.pixelSize.width, pane.entry.pixelSize.height)
        guard nativeMax > 0 else { return 0 }
        let visible = isPaneVisible(pane.id)

        if pane.viewport.viewportPointSize.width <= 0 || pane.viewport.viewportPointSize.height <= 0 {
            if let startupZoom = pendingStartupZoomPercent, visible {
                return Self.targetDecodeMaxPixels(
                    for: pane.entry.pixelSize,
                    zoomFactor: startupZoom / 100.0,
                    isVisible: true
                )
            }
            let initialCap = (visible && layoutPaneCount <= 2) ? 2048 : 1024
            return min(nativeMax, initialCap)
        }

        return Self.targetDecodeMaxPixels(
            for: pane.entry.pixelSize,
            zoomFactor: pane.viewport.zoomFactor,
            isVisible: visible
        )
    }

    private func ensureDecodeQualityForVisiblePanes() {
        for idx in panes.indices {
            guard isPaneVisible(panes[idx].id),
                  case .source(_, let canonicalURL, _, _, _, let currentMax) = panes[idx].entry.kind else {
                continue
            }
            let targetMax = desiredDecodeMaxPixels(for: idx)
            guard targetMax > currentMax, targetMax > panes[idx].inFlightDecodeMaxPixels else {
                continue
            }
            panes[idx].inFlightDecodeMaxPixels = targetMax
            dispatchDecode(
                entryID: panes[idx].id,
                url: canonicalURL,
                maxPixelSize: targetMax,
                generation: panes[idx].entry.loadGeneration
            )
        }
    }

    private func evictFullResIfNeeded(excluding protectedID: UUID? = nil) {
        while totalFullResMemoryBytes > maxFullResMemoryBytes {
            var bestCandidateIndex: Int?
            var bestPriority = Int.max
            var bestAccess = UInt64.max

            for idx in panes.indices {
                let pane = panes[idx]
                guard pane.entry.fullResImage != nil else { continue }
                if pane.id == protectedID && isPaneVisible(pane.id) {
                    continue
                }

                let visible = isPaneVisible(pane.id)
                let nativeMax = max(pane.entry.pixelSize.width, pane.entry.pixelSize.height)
                let targetMax = desiredDecodeMaxPixels(for: idx)

                // Priority 0: hidden panes; 1: visible panes that don't need full-res; 2: other non-protected panes.
                let priority: Int
                if !visible {
                    priority = 0
                } else if targetMax < nativeMax {
                    priority = 1
                } else if pane.id != activeEntryID {
                    priority = 2
                } else {
                    continue
                }

                if priority < bestPriority || (priority == bestPriority && pane.lastAccessOrder < bestAccess) {
                    bestPriority = priority
                    bestAccess = pane.lastAccessOrder
                    bestCandidateIndex = idx
                }
            }

            guard let evictIdx = bestCandidateIndex,
                  case .source(let url, let canonicalURL, let pixelSize, let existingPreview, let fullRes, _) = panes[evictIdx].entry.kind,
                  let fullRes else {
                break
            }

            let retainedPreview = existingPreview ?? ImageSource.makeDownscaledPreview(from: fullRes, maxPixelSize: 1024)
            let previewMax = retainedPreview.map { max($0.width, $0.height) } ?? 0
            panes[evictIdx].entry.kind = .source(
                url: url,
                canonicalURL: canonicalURL,
                pixelSize: pixelSize,
                previewImage: retainedPreview,
                fullResImage: nil,
                decodedMaxPixelSize: previewMax
            )
        }
    }

    private func recordGeneration(_ generation: UInt64, for entryID: UUID) {
        generationLock.lock()
        activeGenerations[entryID] = generation
        generationLock.unlock()
    }

    private func removeGeneration(for entryID: UUID) {
        generationLock.lock()
        activeGenerations.removeValue(forKey: entryID)
        generationLock.unlock()
    }

    private func isGenerationCurrent(entryID: UUID, generation: UInt64) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return activeGenerations[entryID] == generation
    }

    private func dispatchDecode(entryID: UUID, url: URL, maxPixelSize: Int, generation: UInt64) {
        let shouldApplyProfile = applyColorProfile
        if let onRequestImageDecode {
            onRequestImageDecode(entryID, url, shouldApplyProfile, maxPixelSize, generation)
            return
        }
        guard automaticallyDecodeImages else {
            return
        }

        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.decodeSemaphore.wait()
            defer { self.decodeSemaphore.signal() }

            guard self.isGenerationCurrent(entryID: entryID, generation: generation) else {
                return
            }

            do {
                let decoded = try ImageSource.decodeDisplayImage(
                    at: url,
                    maxPixelSize: maxPixelSize,
                    applyColorProfile: shouldApplyProfile
                )
                DispatchQueue.main.async {
                    self.setDecodedImage(decoded, for: entryID, generation: generation, requestedMaxPixels: maxPixelSize)
                }
            } catch {
                DispatchQueue.main.async {
                    self.onWarning?(error.localizedDescription)
                }
            }
        }
    }

    private func scheduleDeferredStateChanged() {
        guard !pendingDeferredNotification else {
            return
        }
        pendingDeferredNotification = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingDeferredNotification = false
            self.notifyStateChanged()
        }
    }

    private func notifyStateChanged() {
        onStateChanged?()
    }

    private func notifyViewportsChanged() {
        if let onViewportsChanged {
            onViewportsChanged()
        } else {
            onStateChanged?()
        }
    }
}
