import RichTextView

public final class RichMarkdownTableConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .table
    public init() {}
    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        guard case .block(.table(let table)) = markup else { return context }
        return context.replacing(tableColumnAlignments: table.alignments.map { alignment in
            switch alignment {
            case .left: return .left
            case .center: return .center
            case .right: return .right
            case .unspecified: return .natural
            }
        })
    }
    public func convert(_ markup: RichMarkdownNode, children: [RichContentNode], context: RichMarkdownConversionContext) -> [RichContentNode] {
        [RichContentNode(id: context.nodeID, type: .table, children: children)]
    }
}

public final class RichMarkdownTableHeadConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .tableHead
    public init() {}
    public func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        let style = context.textStyle
        return context.replacing(textStyle: RichTextStyle(
            bold: true,
            italic: style.italic,
            underline: style.underline,
            strikethrough: style.strikethrough,
            code: style.code,
            fontScale: style.fontScale,
            foregroundColor: style.foregroundColor,
            backgroundColor: style.backgroundColor
        ))
    }
    public func convert(_ markup: RichMarkdownNode, children: [RichContentNode], context: RichMarkdownConversionContext) -> [RichContentNode] {
        [RichContentNode(id: context.nodeID, type: .tableHead, children: children)]
    }
}

public final class RichMarkdownTableBodyConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .tableBody
    public init() {}
    public func convert(_ markup: RichMarkdownNode, children: [RichContentNode], context: RichMarkdownConversionContext) -> [RichContentNode] {
        [RichContentNode(id: context.nodeID, type: .tableBody, children: children)]
    }
}

public final class RichMarkdownTableRowConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .tableRow
    public init() {}
    public func convert(_ markup: RichMarkdownNode, children: [RichContentNode], context: RichMarkdownConversionContext) -> [RichContentNode] {
        [RichContentNode(id: context.nodeID, type: .tableRow, children: children)]
    }
}

public final class RichMarkdownTableCellConverter: RichMarkdownNodeConverting {
    public let kind: RichMarkdownNode.Kind = .tableCell
    public init() {}
    public func convert(_ markup: RichMarkdownNode, children: [RichContentNode], context: RichMarkdownConversionContext) -> [RichContentNode] {
        let column = context.path.last ?? 0
        return [RichContentNode(
            id: context.nodeID,
            type: .tableCell,
            content: RichTableCellContent(alignment: alignment(for: column, context: context)),
            children: children
        )]
    }

    private func alignment(
        for column: Int,
        context: RichMarkdownConversionContext
    ) -> RichTableCellAlignment {
        guard context.tableColumnAlignments.indices.contains(column) else { return .natural }
        return context.tableColumnAlignments[column]
    }
}
