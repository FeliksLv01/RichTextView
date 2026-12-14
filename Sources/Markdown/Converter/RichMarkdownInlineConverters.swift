import Foundation
import RichTextView

public final class RichMarkdownLinkConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .link
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .inline(.link(let link, _)) = markup else { return children }
        return [RichContentNode(
            id: context.nodeID,
            type: .link,
            content: RichLinkContent(
                href: link.url,
                title: link.title ?? "",
                icon: ""
            ),
            children: children,
            action: URL(string: link.url).map { RichAction(.link($0)) }
        )]
    }
}

public final class RichMarkdownImageConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .image
    static let previewSource = "pending-" + UUID().uuidString
    private let imageSize: CGSize

    public init(imageSize: CGSize) {
        precondition(imageSize.width > 0 && imageSize.height > 0, "Markdown image size must be positive")
        self.imageSize = imageSize
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .inline(.image(let image, _)) = markup else { return [] }
        let title = children.compactMap { $0.content(as: RichTextContent.self)?.text }.joined()
        return [RichContentNode(
            id: context.nodeID,
            type: .image,
            content: RichImageContent(
                source: image.url == Self.previewSource ? "" : image.url,
                title: image.title ?? title,
                size: imageSize,
                isPlaceholder: image.url == Self.previewSource
            )
        )]
    }
}

public final class RichMarkdownInlineHTMLConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .inlineHTML
    private let resolver: (any RichMarkdownHTMLResolving)?

    public init(resolver: (any RichMarkdownHTMLResolving)? = nil) {
        self.resolver = resolver
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .inline(.html(let html)) = markup else { return [] }
        return resolver?.resolve(literal: html, isBlock: false, context: context)
            ?? [RichContentNode(
                id: context.nodeID,
                type: .markdownHTML,
                content: RichMarkdownLiteralContent(literal: html)
            )]
    }
}

public final class RichMarkdownHTMLBlockConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .htmlBlock
    private let resolver: (any RichMarkdownHTMLResolving)?

    public init(resolver: (any RichMarkdownHTMLResolving)? = nil) {
        self.resolver = resolver
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .block(.html(let html)) = markup else { return [] }
        return resolver?.resolve(literal: html, isBlock: true, context: context)
            ?? [RichContentNode(
                id: context.nodeID,
                type: .markdownHTML,
                content: RichMarkdownLiteralContent(literal: html)
            )]
    }
}
