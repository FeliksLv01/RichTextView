import MarkdownSyntax

/// A view of a syntax node, including the structural parts of lists and tables.
public enum RichMarkdownNode: Sendable {
    case document(MarkdownDocument)
    case block(MarkdownBlock)
    case inline(MarkdownInline)
    case listItem(MarkdownListItem)
    case tableHead(MarkdownTable.Row)
    case tableBody([MarkdownTable.Row])
    case tableRow(MarkdownTable.Row)
    case tableCell([MarkdownInline])

    public enum Kind: Hashable, Sendable {
        case document, paragraph, heading, blockQuote, orderedList, unorderedList, listItem
        case codeBlock, htmlBlock, mathBlock, thematicBreak, footnoteDefinition
        case table, tableHead, tableBody, tableRow, tableCell
        case text, inlineCode, inlineHTML, inlineMath, strong, emphasis, strikethrough
        case link, image, softBreak, lineBreak, attributes, footnoteReference
    }

    public var kind: Kind {
        switch self {
        case .document: return .document
        case .listItem: return .listItem
        case .tableHead: return .tableHead
        case .tableBody: return .tableBody
        case .tableRow: return .tableRow
        case .tableCell: return .tableCell
        case .block(let block):
            switch block {
            case .paragraph: return .paragraph
            case .heading: return .heading
            case .quote: return .blockQuote
            case .list(let start, _): return start == nil ? .unorderedList : .orderedList
            case .code: return .codeBlock
            case .html: return .htmlBlock
            case .math: return .mathBlock
            case .thematicBreak: return .thematicBreak
            case .table: return .table
            case .footnoteDefinition: return .footnoteDefinition
            }
        case .inline(let inline):
            switch inline {
            case .text: return .text
            case .code, .symbol: return .inlineCode
            case .html: return .inlineHTML
            case .math: return .inlineMath
            case .strong: return .strong
            case .emphasis: return .emphasis
            case .strikethrough: return .strikethrough
            case .link: return .link
            case .image: return .image
            case .softBreak: return .softBreak
            case .hardBreak: return .lineBreak
            case .attributes: return .attributes
            case .footnoteReference: return .footnoteReference
            }
        }
    }

    func forEachChild(_ visit: (RichMarkdownNode) -> Void) {
        switch self {
        case .document(let document):
            document.blocks.forEach { visit(.block($0)) }
        case .block(.quote(let blocks)), .block(.footnoteDefinition(_, let blocks)):
            blocks.forEach { visit(.block($0)) }
        case .block(.list(_, let items)):
            items.forEach { visit(.listItem($0)) }
        case .listItem(let item):
            item.blocks.forEach { visit(.block($0)) }
        case .block(.table(let table)):
            visit(.tableHead(table.header))
            visit(.tableBody(table.rows))
        case .tableHead(let row), .tableRow(let row):
            row.forEach { visit(.tableCell($0)) }
        case .tableBody(let rows):
            rows.forEach { visit(.tableRow($0)) }
        case .tableCell(let content), .block(.paragraph(let content)), .block(.heading(_, let content)),
             .inline(.emphasis(let content)), .inline(.strong(let content)), .inline(.strikethrough(let content)),
             .inline(.link(_, let content)), .inline(.image(_, let content)), .inline(.attributes(_, let content)):
            content.forEach { visit(.inline($0)) }
        default: break
        }
    }
}
