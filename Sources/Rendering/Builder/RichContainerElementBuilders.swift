
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public final class RichRootElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.root
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichContainerElement(id: node.id, children: children, spacing: context.configuration.metrics.blockSpacing)
    }
}

public final class RichParagraphElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.paragraph
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichContainerElement(id: node.id, children: children)
    }
}

public final class RichInlineElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.inline
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichContainerElement(
            id: node.id,
            children: children,
            display: .inline
        )
    }
}

public final class RichHeadingElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.heading
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichContainerElement(id: node.id, children: children)
    }
}

public final class RichCodeBlockElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.codeBlock
    private let lock = NSLock()
    private var cachedHighlighter: (any RichCodeBlockHighlighter)?

    public init() {}

    private func highlighter(for style: RichCodeBlockStyle) -> (any RichCodeBlockHighlighter)? {
        lock.withLock {
            guard let theme = style.theme else {
                cachedHighlighter = nil
                return nil
            }
            if let cachedHighlighter, cachedHighlighter.theme == theme, cachedHighlighter.font == style.font {
                return cachedHighlighter
            }
            let highlighter = theme.makeHighlighter(theme, style.font)
            cachedHighlighter = highlighter
            return highlighter
        }
    }

    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        let content = node.content(as: RichCodeBlockContent.self) ?? RichCodeBlockContent()
        let source = node.children.map(\.plainText).joined()
        let code = source.trimmingCharacters(in: .newlines)
        // Exclude the Markdown line terminator before the closing fence, preserving blank lines in the code.
        let copyText = source.last?.isNewline == true ? String(source.dropLast()) : source
        let style = context.configuration.codeBlock
        let presentation = context.resolver?.codeBlockPresentation(
            for: node,
            content: content,
            code: code,
            context: context
        ) ?? highlighter(for: style)?.presentation(
            for: code,
            language: content.language,
            nodeID: node.id,
            streaming: context.streaming || content.isStreaming
        )
        let overflowBehavior = style.overflowBehavior
        let attributedCode = normalizedCode(
            presentation?.attributedCode ?? NSAttributedString(string: code),
            style: style,
            lineBreakMode: overflowBehavior == .wrapAndCollapse ? .byCharWrapping : .byClipping
        )
        return RichCodeBlockElement(
            id: node.id,
            textID: node.children.first?.id ?? "\(node.id)/code",
            code: code,
            copyText: copyText,
            attributedCode: attributedCode,
            content: content,
            action: node.action,
            presentation: presentation,
            style: style
        )
    }

    private func normalizedCode(
        _ attributedCode: NSAttributedString,
        style: RichCodeBlockStyle,
        lineBreakMode: NSLineBreakMode
    ) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: attributedCode)
        let range = NSRange(location: 0, length: text.length)
        let defaults: [NSAttributedString.Key: Any] = [
            .font: style.font,
            .foregroundColor: style.textColor,
            .paragraphStyle: codeParagraphStyle(lineBreakMode: lineBreakMode)
        ]
        for (key, value) in defaults {
            text.enumerateAttribute(key, in: range) { attribute, missingRange, _ in
                if attribute == nil {
                    text.addAttribute(key, value: value, range: missingRange)
                }
            }
        }
        text.enumerateAttribute(.paragraphStyle, in: range) { value, paragraphRange, _ in
            let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                ?? codeParagraphStyle(lineBreakMode: lineBreakMode)
            style.lineBreakMode = lineBreakMode
            text.addAttribute(.paragraphStyle, value: style, range: paragraphRange)
        }
        return text
    }

    private func codeParagraphStyle(lineBreakMode: NSLineBreakMode) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 22
        style.lineBreakMode = lineBreakMode
        return style
    }
}

public final class RichDividerElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.divider
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichDividerElement(
            id: node.id,
            color: context.configuration.dividerColor,
            lineHeight: context.configuration.dividerHeight,
            extent: context.configuration.dividerExtent
        )
    }
}

public final class RichColumnsElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.columns
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichContainerElement(id: node.id, children: children, spacing: context.configuration.metrics.blockSpacing)
    }
}

public final class RichColumnElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.column
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichContainerElement(id: node.id, children: children, spacing: context.configuration.metrics.blockSpacing)
    }
}

public final class RichReferenceElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.reference
    public init() {}
    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        RichContainerElement(id: node.id, children: children, spacing: context.configuration.metrics.blockSpacing)
    }
}
