import RichTextView

public final class RichMarkdownTextConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .text
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .inline(.text(let text)) = markup else { return [] }
        return [RichContentNode(
            id: context.nodeID,
            type: .text,
            content: RichTextContent(text: text, style: context.textStyle)
        )]
    }
}

public final class RichMarkdownStrongConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .strong
    public init() {}

    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        context.replacing(textStyle: context.textStyle.replacing(bold: true))
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        children
    }
}

public final class RichMarkdownEmphasisConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .emphasis
    public init() {}

    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        context.replacing(textStyle: context.textStyle.replacing(italic: true))
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        children
    }
}

public final class RichMarkdownStrikethroughConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .strikethrough
    public init() {}

    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        context.replacing(textStyle: context.textStyle.replacing(strikethrough: true))
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        children
    }
}

public final class RichMarkdownInlineMathConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .inlineMath

    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .inline(.math(let math)) = markup else { return [] }
        return [RichContentNode(
            id: context.nodeID,
            type: .math,
            content: RichMathContent(latex: math, isBlock: false)
        )]
    }
}

public final class RichMarkdownInlineCodeConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .inlineCode
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        let code: String
        switch markup {
        case .inline(.code(let value)), .inline(.symbol(let value)): code = value
        default: return []
        }
        return [RichContentNode(
            id: context.nodeID,
            type: .text,
            content: RichTextContent(
                text: code,
                style: context.textStyle.replacing(code: true)
            )
        )]
    }
}

public final class RichMarkdownSoftBreakConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .softBreak
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        [RichContentNode(
            id: context.nodeID,
            type: .text,
            content: RichTextContent(text: "\n", style: context.textStyle)
        )]
    }
}

public final class RichMarkdownLineBreakConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .lineBreak
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        [RichContentNode(
            id: context.nodeID,
            type: .text,
            content: RichTextContent(text: "\n", style: context.textStyle)
        )]
    }
}

private extension RichTextStyle {
    func replacing(
        bold: Bool? = nil,
        italic: Bool? = nil,
        underline: Bool? = nil,
        strikethrough: Bool? = nil,
        code: Bool? = nil
    ) -> RichTextStyle {
        RichTextStyle(
            bold: bold ?? self.bold,
            italic: italic ?? self.italic,
            underline: underline ?? self.underline,
            strikethrough: strikethrough ?? self.strikethrough,
            code: code ?? self.code,
            fontScale: fontScale,
            foregroundColor: foregroundColor,
            backgroundColor: backgroundColor
        )
    }
}
