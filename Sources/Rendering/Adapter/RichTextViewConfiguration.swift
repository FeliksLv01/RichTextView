#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct RichContentLayoutMetrics: Equatable, Sendable {
    public var blockSpacing: CGFloat
    public var listIndent: CGFloat
    public var blockQuoteIndicatorWidth: CGFloat
    public var blockQuoteContentSpacing: CGFloat

    public init(
        blockSpacing: CGFloat = 8,
        listIndent: CGFloat = 24,
        blockQuoteIndicatorWidth: CGFloat = 2,
        blockQuoteContentSpacing: CGFloat = 8
    ) {
        self.blockSpacing = blockSpacing
        self.listIndent = listIndent
        self.blockQuoteIndicatorWidth = blockQuoteIndicatorWidth
        self.blockQuoteContentSpacing = blockQuoteContentSpacing
    }
}

public struct RichContentResolvedLink: Equatable, Sendable {
    public let title: String?
    public let icon: String?

    public init(title: String? = nil, icon: String? = nil) {
        self.title = title
        self.icon = icon
    }
}

public struct RichTableStyle: Equatable, @unchecked Sendable {
    public var cellInsets: RichEdgeInsets
    public var minimumColumnWidth: CGFloat {
        didSet {
            minimumColumnWidth = max(1, minimumColumnWidth)
            maximumColumnWidth = max(minimumColumnWidth, maximumColumnWidth)
        }
    }
    public var maximumColumnWidth: CGFloat {
        didSet { maximumColumnWidth = max(minimumColumnWidth, maximumColumnWidth) }
    }
    public var minimumRowHeight: CGFloat {
        didSet { minimumRowHeight = max(1, minimumRowHeight) }
    }
    public var borderColor: RichColor
    public var borderWidth: CGFloat {
        didSet { borderWidth = max(0, borderWidth) }
    }
    public var cornerRadius: CGFloat {
        didSet { cornerRadius = max(0, cornerRadius) }
    }
    public var headerBackgroundColor: RichColor

    public init(
        cellInsets: RichEdgeInsets = RichEdgeInsets(top: 8, left: 8, bottom: 8, right: 8),
        minimumColumnWidth: CGFloat = 64,
        maximumColumnWidth: CGFloat = 280,
        minimumRowHeight: CGFloat = 36,
        borderColor: RichColor = .separator,
        borderWidth: CGFloat = 1,
        cornerRadius: CGFloat = 4,
        headerBackgroundColor: RichColor = .tertiarySystemFill
    ) {
        self.cellInsets = cellInsets
        self.minimumColumnWidth = max(1, minimumColumnWidth)
        self.maximumColumnWidth = max(self.minimumColumnWidth, maximumColumnWidth)
        self.minimumRowHeight = max(1, minimumRowHeight)
        self.borderColor = borderColor
        self.borderWidth = max(0, borderWidth)
        self.cornerRadius = max(0, cornerRadius)
        self.headerBackgroundColor = headerBackgroundColor
    }

    var maximumCellContentWidth: CGFloat {
        max(1, maximumColumnWidth - cellInsets.left - cellInsets.right)
    }

    public static let standard = RichTableStyle()
}

public struct RichMentionPresentation {
    public let displayText: String
    public let isHighlighted: Bool
    public let foregroundColor: RichColor?
    public let trailingElement: RichElement?

    public init(
        displayText: String,
        isHighlighted: Bool,
        foregroundColor: RichColor? = nil,
        trailingElement: RichElement? = nil
    ) {
        self.displayText = displayText
        self.isHighlighted = isHighlighted
        self.foregroundColor = foregroundColor
        self.trailingElement = trailingElement
    }
}

public struct RichInlineImagePresentation {
    public let source: RichImageSource
    public let size: CGSize
    public let contentInsets: RichEdgeInsets
    public let copyText: String?
    public let accessibilityLabel: String?

    public init(
        source: RichImageSource,
        size: CGSize,
        contentInsets: RichEdgeInsets = .zero,
        copyText: String? = nil,
        accessibilityLabel: String? = nil
    ) {
        self.source = source
        self.size = size
        self.contentInsets = contentInsets
        self.copyText = copyText
        self.accessibilityLabel = accessibilityLabel
    }
}

public struct RichCodeBlockPresentation {
    public let attributedCode: NSAttributedString
    public let backgroundColor: RichColor?
    public let contentInsets: RichContainerInsets?
    public let cornerRadius: CGFloat?

    public init(
        attributedCode: NSAttributedString,
        backgroundColor: RichColor? = nil,
        contentInsets: RichContainerInsets? = nil,
        cornerRadius: CGFloat? = nil
    ) {
        self.attributedCode = NSAttributedString(attributedString: attributedCode)
        self.backgroundColor = backgroundColor
        self.contentInsets = contentInsets
        self.cornerRadius = cornerRadius
    }
}

public enum RichCodeBlockOverflowBehavior: Hashable, Sendable {
    case wrapAndCollapse
    case horizontalScroll
}

public protocol RichContentPresentationResolving: AnyObject {
    /// Immutable value containing every external input used by presentation methods.
    associatedtype Inputs: Hashable
    var inputs: Inputs { get }
    func overrideElement(for node: RichContentNode, context: RichContentRenderContext) -> RichElement?
    func mentionPresentation(for node: RichContentNode, content: RichMentionContent) -> RichMentionPresentation?
    func emojiPresentation(for node: RichContentNode, content: RichEmojiContent) -> RichInlineImagePresentation?
    func imageSource(for node: RichContentNode, content: RichImageContent) -> RichImageSource?
    func codeBlockPresentation(
        for node: RichContentNode,
        content: RichCodeBlockContent,
        code: String,
        context: RichContentRenderContext
    ) -> RichCodeBlockPresentation?
    func linkIconPresentation(for node: RichContentNode, content: RichLinkContent) -> RichInlineImagePresentation?
    func resolvedLink(for node: RichContentNode, content: RichLinkContent) -> RichContentResolvedLink?
}

public extension RichContentPresentationResolving {
    func overrideElement(for node: RichContentNode, context: RichContentRenderContext) -> RichElement? { nil }
    func mentionPresentation(for node: RichContentNode, content: RichMentionContent) -> RichMentionPresentation? { nil }
    func emojiPresentation(for node: RichContentNode, content: RichEmojiContent) -> RichInlineImagePresentation? { nil }
    func imageSource(for node: RichContentNode, content: RichImageContent) -> RichImageSource? { nil }
    func codeBlockPresentation(
        for node: RichContentNode,
        content: RichCodeBlockContent,
        code: String,
        context: RichContentRenderContext
    ) -> RichCodeBlockPresentation? { nil }
    func linkIconPresentation(for node: RichContentNode, content: RichLinkContent) -> RichInlineImagePresentation? { nil }
    func resolvedLink(for node: RichContentNode, content: RichLinkContent) -> RichContentResolvedLink? { nil }
}

public struct RichTextViewConfiguration {
    public var font: RichFont
    private var explicitLineHeight: CGFloat?
    public var lineHeight: CGFloat {
        get { explicitLineHeight ?? font.lineHeight }
        set { explicitLineHeight = newValue }
    }
    public var textColor: RichColor
    public var secondaryTextColor: RichColor
    public var linkColor: RichColor
    public var currentMentionTextColor: RichColor
    public var currentMentionBackgroundColor: RichColor
    public var mentionSpacing: CGFloat {
        didSet { mentionSpacing = max(0, mentionSpacing) }
    }
    public var contrastBackgroundColor: RichColor
    public var blockQuoteColor: RichColor
    public var inlineCode: RichInlineCodeStyle
    public var codeBlock: RichCodeBlockStyle
    public var math: RichMathRendering?
    public var tableStyle: RichTableStyle
    private var dividerColorOverride: RichColor?
    public var dividerColor: RichColor {
        get { dividerColorOverride ?? blockQuoteColor }
        set { dividerColorOverride = newValue }
    }
    public var dividerHeight: CGFloat
    public var dividerExtent: CGFloat
    public var highlightTextColor: RichColor
    public var highlightBackgroundColor: RichColor
    public var highlightedMentionIDs: Set<String>
    public var highlightTokens: [String]
    public var resolvedLinks: [String: RichContentResolvedLink]
    public var excludedNodeIDs: Set<String>
    public var leadingElements: [RichElement]
    public var metrics: RichContentLayoutMetrics
    private var commandTextColorOverride: RichColor?
    public var commandTextColor: RichColor {
        get { commandTextColorOverride ?? textColor }
        set { commandTextColorOverride = newValue }
    }
    public var textForegroundColorResolver: ((RichColor?, RichColor?, RichColor, RichColor) -> RichColor)?

    public static var standard: Self { Self() }

    public init(
        font: RichFont = .preferredFont(forTextStyle: .body),
        lineHeight: CGFloat? = nil,
        textColor: RichColor = .label,
        secondaryTextColor: RichColor = .secondaryLabel,
        linkColor: RichColor = .link,
        currentMentionTextColor: RichColor = .label,
        currentMentionBackgroundColor: RichColor = .tertiarySystemFill,
        mentionSpacing: CGFloat = 4,
        contrastBackgroundColor: RichColor = .secondarySystemBackground,
        blockQuoteColor: RichColor = .separator,
        inlineCode: RichInlineCodeStyle = .init(),
        codeBlock: RichCodeBlockStyle = .init(),
        math: RichMathRendering? = nil,
        tableStyle: RichTableStyle = .standard,
        highlightTextColor: RichColor = .label,
        highlightBackgroundColor: RichColor = .systemYellow,
        highlightedMentionIDs: Set<String> = [],
        highlightTokens: [String] = [],
        resolvedLinks: [String: RichContentResolvedLink] = [:],
        excludedNodeIDs: Set<String> = [],
        leadingElements: [RichElement] = [],
        metrics: RichContentLayoutMetrics = RichContentLayoutMetrics(),
        commandTextColor: RichColor? = nil,
        dividerColor: RichColor? = nil,
        dividerHeight: CGFloat = 1,
        dividerExtent: CGFloat = 9,
        textForegroundColorResolver: ((RichColor?, RichColor?, RichColor, RichColor) -> RichColor)? = nil
    ) {
        self.font = font
        explicitLineHeight = lineHeight
        self.textColor = textColor
        self.secondaryTextColor = secondaryTextColor
        self.linkColor = linkColor
        self.currentMentionTextColor = currentMentionTextColor
        self.currentMentionBackgroundColor = currentMentionBackgroundColor
        self.mentionSpacing = max(0, mentionSpacing)
        self.contrastBackgroundColor = contrastBackgroundColor
        self.blockQuoteColor = blockQuoteColor
        self.inlineCode = inlineCode
        self.codeBlock = codeBlock
        self.math = math
        self.tableStyle = tableStyle
        dividerColorOverride = dividerColor
        self.dividerHeight = dividerHeight
        self.dividerExtent = dividerExtent
        self.highlightTextColor = highlightTextColor
        self.highlightBackgroundColor = highlightBackgroundColor
        self.highlightedMentionIDs = highlightedMentionIDs
        self.highlightTokens = highlightTokens
        self.resolvedLinks = resolvedLinks
        self.excludedNodeIDs = excludedNodeIDs
        self.leadingElements = leadingElements
        self.metrics = metrics
        commandTextColorOverride = commandTextColor
        self.textForegroundColorResolver = textForegroundColorResolver
    }
}

public struct RichContentRenderContext {
    public let streaming: Bool
    public let constrainedWidth: CGFloat
    public let configuration: RichTextViewConfiguration
    public let resolver: (any RichContentPresentationResolving)?
    let needsLeadingInlineSpacing: Bool
    let needsTrailingInlineSpacing: Bool

    public init(
        constrainedWidth: CGFloat,
        configuration: RichTextViewConfiguration,
        resolver: (any RichContentPresentationResolving)? = nil,
        streaming: Bool = false
    ) {
        self.streaming = streaming
        self.constrainedWidth = constrainedWidth
        self.configuration = configuration
        self.resolver = resolver
        needsLeadingInlineSpacing = false
        needsTrailingInlineSpacing = false
    }

    init(
        constrainedWidth: CGFloat,
        configuration: RichTextViewConfiguration,
        resolver: (any RichContentPresentationResolving)?,
        streaming: Bool,
        needsLeadingInlineSpacing: Bool,
        needsTrailingInlineSpacing: Bool
    ) {
        self.streaming = streaming
        self.constrainedWidth = constrainedWidth
        self.configuration = configuration
        self.resolver = resolver
        self.needsLeadingInlineSpacing = needsLeadingInlineSpacing
        self.needsTrailingInlineSpacing = needsTrailingInlineSpacing
    }
}

extension RichTextViewConfiguration {
    func matchesForReuse(_ other: Self) -> Bool {
        guard textForegroundColorResolver == nil, other.textForegroundColorResolver == nil,
              leadingElements.isEmpty, other.leadingElements.isEmpty else { return false }
        return font == other.font
            && lineHeight == other.lineHeight
            && textColor == other.textColor
            && secondaryTextColor == other.secondaryTextColor
            && linkColor == other.linkColor
            && currentMentionTextColor == other.currentMentionTextColor
            && currentMentionBackgroundColor == other.currentMentionBackgroundColor
            && mentionSpacing == other.mentionSpacing
            && contrastBackgroundColor == other.contrastBackgroundColor
            && blockQuoteColor == other.blockQuoteColor
            && inlineCode == other.inlineCode
            && codeBlock == other.codeBlock
            && math == other.math
            && tableStyle == other.tableStyle
            && dividerColor == other.dividerColor
            && dividerHeight == other.dividerHeight
            && dividerExtent == other.dividerExtent
            && highlightTextColor == other.highlightTextColor
            && highlightBackgroundColor == other.highlightBackgroundColor
            && highlightedMentionIDs == other.highlightedMentionIDs
            && highlightTokens == other.highlightTokens
            && resolvedLinks == other.resolvedLinks
            && excludedNodeIDs == other.excludedNodeIDs
            && metrics == other.metrics
            && commandTextColor == other.commandTextColor
    }
}
