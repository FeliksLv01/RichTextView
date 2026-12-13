import RichTextView

public final class RichMarkdownDocumentConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .document
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        [RichContentNode(id: context.documentID, type: .root, children: children)]
    }
}

public final class RichMarkdownParagraphConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .paragraph
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        [RichContentNode(id: context.nodeID, type: .paragraph, children: children)]
    }
}

public final class RichMarkdownHeadingConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .heading
    public init() {}

    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        guard case .block(.heading(let level, _)) = markup else { return context }
        let fontScales = [1.5, 1.35, 1.25, 1.15, 1.08, 1]
        return context.replacing(textStyle: RichTextStyle(
            bold: true,
            italic: context.textStyle.italic,
            underline: context.textStyle.underline,
            strikethrough: context.textStyle.strikethrough,
            code: context.textStyle.code,
            fontScale: fontScales[min(max(level, 1), 6) - 1],
            foregroundColor: context.textStyle.foregroundColor,
            backgroundColor: context.textStyle.backgroundColor
        ))
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .block(.heading(let level, _)) = markup else { return children }
        return [RichContentNode(
            id: context.nodeID,
            type: .heading,
            content: RichHeadingContent(level: level),
            children: children
        )]
    }
}

public final class RichMarkdownBlockQuoteConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .blockQuote
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        [RichContentNode(id: context.nodeID, type: .blockQuote, children: children)]
    }
}

public final class RichMarkdownMathBlockConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .mathBlock

    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .block(.math(let math)) = markup else { return [] }
        return [RichContentNode(
            id: context.nodeID,
            type: .math,
            content: RichMathContent(latex: math, isBlock: true)
        )]
    }
}

public final class RichMarkdownCodeBlockConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .codeBlock
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        guard case .block(.code(let language, let source, let closed)) = markup else { return [] }
        let style = RichTextStyle(
            bold: context.textStyle.bold,
            italic: context.textStyle.italic,
            underline: context.textStyle.underline,
            strikethrough: context.textStyle.strikethrough,
            code: true,
            fontScale: context.textStyle.fontScale,
            foregroundColor: context.textStyle.foregroundColor,
            backgroundColor: context.textStyle.backgroundColor
        )
        let text = RichContentNode(
            id: "\(context.nodeID)/text",
            type: .text,
            content: RichTextContent(text: source, style: style)
        )
        return [RichContentNode(
            id: context.nodeID,
            type: .codeBlock,
            content: RichCodeBlockContent(language: language, isStreaming: context.streaming && !closed),
            children: [text]
        )]
    }
}

public final class RichMarkdownThematicBreakConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .thematicBreak
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        [RichContentNode(id: context.nodeID, type: .divider)]
    }
}
