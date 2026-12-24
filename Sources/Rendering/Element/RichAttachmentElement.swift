#if os(macOS)
import AppKit
#else
import UIKit
#endif

public enum RichVerticalAlignment: Sendable {
    case top
    case center
    case bottom
    case baseline
}

public struct RichAttachmentMetrics: Equatable, Sendable {
    public let size: CGSize
    public let padding: RichEdgeInsets
    public let verticalAlignment: RichVerticalAlignment

    public init(
        size: CGSize,
        padding: RichEdgeInsets = .zero,
        verticalAlignment: RichVerticalAlignment = .center
    ) {
        self.size = size
        self.padding = padding
        self.verticalAlignment = verticalAlignment
    }

    public var occupiedSize: CGSize {
        CGSize(
            width: size.width + padding.left + padding.right,
            height: size.height + padding.top + padding.bottom
        )
    }
}

public protocol RichAttachmentViewProvider: AnyObject {
    /// Creates the view. The attachment manager calls updateView once before mounting it.
    @MainActor
    func makeView() -> RichPlatformView
    @MainActor
    func updateView(_ view: RichPlatformView)
    @MainActor
    func prepareForReuse(_ view: RichPlatformView)
}

public extension RichAttachmentViewProvider {
    @MainActor
    func prepareForReuse(_ view: RichPlatformView) {}
}

public final class RichAttachmentElement: RichElement, @unchecked Sendable {
    public let metrics: RichAttachmentMetrics
    public let font: RichFont?
    public let reuseIdentifier: String
    public let provider: any RichAttachmentViewProvider
    public let copyText: String?
    public let accessibilityLabel: String?
    public let isSelectable: Bool

    public init(
        id: String,
        metrics: RichAttachmentMetrics,
        font: RichFont? = nil,
        reuseIdentifier: String,
        provider: any RichAttachmentViewProvider,
        copyText: String? = nil,
        accessibilityLabel: String? = nil,
        isSelectable: Bool = false,
        display: RichElementDisplay = .block
    ) {
        precondition(!reuseIdentifier.isEmpty, "Attachment reuse identifier must not be empty")
        self.metrics = metrics
        self.font = font
        self.reuseIdentifier = reuseIdentifier
        self.provider = provider
        self.copyText = copyText
        self.accessibilityLabel = accessibilityLabel
        self.isSelectable = isSelectable
        super.init(id: id, display: display)
    }
}
