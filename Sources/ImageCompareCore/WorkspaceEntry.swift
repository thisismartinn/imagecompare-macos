import CoreGraphics
import Foundation

public struct WorkspaceEntry: @unchecked Sendable {
    public enum Kind: @unchecked Sendable {
        case source(url: URL, canonicalURL: URL, pixelSize: PixelSize, image: CGImage?)
        case heatmap(image: CGImage, ssim: Double)
    }

    public let id: UUID
    public var kind: Kind
    public var title: String
    public var subtitle: String
    public var loadGeneration: UInt64

    public init(
        id: UUID = UUID(),
        kind: Kind,
        title: String,
        subtitle: String,
        loadGeneration: UInt64 = 1
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.loadGeneration = loadGeneration
    }

    public var isSource: Bool {
        if case .source = kind { return true }
        return false
    }

    public var isHeatmap: Bool {
        if case .heatmap = kind { return true }
        return false
    }

    public var sourceURL: URL? {
        if case .source(let url, _, _, _) = kind { return url }
        return nil
    }

    public var canonicalSourceURL: URL? {
        if case .source(_, let canonicalURL, _, _) = kind { return canonicalURL }
        return nil
    }

    public var pixelSize: PixelSize {
        switch kind {
        case .source(_, _, let pixelSize, _):
            return pixelSize
        case .heatmap(let image, _):
            return PixelSize(width: image.width, height: image.height)
        }
    }

    public var image: CGImage? {
        switch kind {
        case .source(_, _, _, let image):
            return image
        case .heatmap(let image, _):
            return image
        }
    }

    public var ssimScore: Double? {
        if case .heatmap(_, let ssim) = kind { return ssim }
        return nil
    }

    public static func makeSource(
        url: URL,
        canonicalURL: URL,
        pixelSize: PixelSize,
        fileSizeBytes: Int64
    ) -> WorkspaceEntry {
        let title = url.lastPathComponent
        let resolution = "\(pixelSize.width)x\(pixelSize.height)"
        let sizeText = formatFileSize(fileSizeBytes)
        return WorkspaceEntry(
            kind: .source(url: url, canonicalURL: canonicalURL, pixelSize: pixelSize, image: nil),
            title: title,
            subtitle: "\(resolution) • \(sizeText)"
        )
    }

    public static func makeHeatmap(image: CGImage, ssim: Double) -> WorkspaceEntry {
        WorkspaceEntry(
            kind: .heatmap(image: image, ssim: ssim),
            title: "Heatmap",
            subtitle: String(format: "SSIM %.6f", ssim)
        )
    }

    public static func formatFileSize(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(max(0, bytes)) B"
        }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1024.0
        var unitIndex = 0
        while value >= 1024.0 && unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        return String(format: "%.2f %@", value, units[unitIndex])
    }
}

public struct PaneState: @unchecked Sendable {
    public var entry: WorkspaceEntry
    public var viewport: ViewportState
    public var isSynchronizationLocked: Bool
    public var localBestFitActive: Bool

    public var id: UUID { entry.id }

    public init(
        entry: WorkspaceEntry,
        viewport: ViewportState? = nil,
        isSynchronizationLocked: Bool = false,
        localBestFitActive: Bool = false
    ) {
        self.entry = entry
        var initialViewport = viewport ?? ViewportState(imagePixelSize: entry.pixelSize)
        initialViewport.resetForImageSize(entry.pixelSize)
        self.viewport = initialViewport
        self.isSynchronizationLocked = isSynchronizationLocked
        self.localBestFitActive = localBestFitActive
    }
}
