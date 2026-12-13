import RichTextView

public final class RichMarkdownOrderedListConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .orderedList
    public init() {}

    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        guard case .block(.list(let start?, _)) = markup else { return context }
        return context.replacing(
            listKind: .ordered(start: start),
            listLevel: context.listLevel + 1
        )
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        children
    }
}

public final class RichMarkdownUnorderedListConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .unorderedList
    public init() {}

    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        context.replacing(listKind: .unordered, listLevel: context.listLevel + 1)
    }

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        children
    }
}

public final class RichMarkdownListItemConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .listItem
    public init() {}

    public func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        let nodeType: RichContentNodeType
        let index: Int?
        switch context.listKind {
        case .ordered(let start):
            nodeType = .numberedList
            index = start + (context.path.last ?? 0)
        case .unordered:
            nodeType = .bulletedList
            index = nil
        case .none:
            return children
        }
        return [RichContentNode(
            id: context.nodeID,
            type: nodeType,
            content: RichListContent(level: context.listLevel, index: index),
            children: children
        )]
    }
}
