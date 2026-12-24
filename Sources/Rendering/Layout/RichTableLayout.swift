#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct RichTableCellLayout: Sendable {
    let snapshot: RichElementSnapshot
    let layout: RichTextLayout
    let frame: CGRect
}

struct RichTableLayoutModel: @unchecked Sendable {
    let id: String
    let rows: [[RichTableCellLayout]]
    let columnEdges: [CGFloat]
    let rowEdges: [CGFloat]
    let headerRows: IndexSet
    let viewportSize: CGSize
    let contentSize: CGSize
    let style: RichTableStyle
    let copyText: String
    let remoteImageSources: [String: RichImageSource]
}

enum RichTableLayoutBuilder {
    static func make(
        id: String,
        rows: [(RichTableRowElement, Bool)],
        constrainedWidth: CGFloat,
        style: RichTableStyle,
        engine: RichTextLayoutEngine = .shared
    ) -> RichTableLayoutModel? {
        let columnCount = rows.map { $0.0.cells.count }.max() ?? 0
        guard columnCount > 0, constrainedWidth > 0 else { return nil }
        let maximumContentWidth = style.maximumCellContentWidth
        var preparedRows: [(cells: [RichElementSnapshot], isHeader: Bool)] = []
        var columnWidths = Array(repeating: style.minimumColumnWidth, count: columnCount)

        for (row, isHeader) in rows {
            if RichTextLayoutEngine.shouldCancel { return nil }
            var cells: [RichElementSnapshot] = []
            for (index, cell) in row.cells.enumerated() {
                if RichTextLayoutEngine.shouldCancel { return nil }
                let alignedSnapshot = snapshot(for: cell)
                let intrinsicLayout = engine.layout(
                    snapshot: snapshot(for: cell, appliesAlignment: false),
                    constrainedTo: CGSize(width: maximumContentWidth, height: .greatestFiniteMagnitude),
                    cachesLayouts: false
                )
                let width = min(
                    style.maximumColumnWidth,
                    max(
                        style.minimumColumnWidth,
                        intrinsicLayout.contentSize.width + style.cellInsets.left + style.cellInsets.right
                    )
                )
                columnWidths[index] = max(columnWidths[index], width)
                cells.append(alignedSnapshot)
            }
            preparedRows.append((cells, isHeader))
        }

        var sources: [String: RichImageSource] = [:]
        var cellRows: [[RichTableCellLayout]] = []
        var rowEdges: [CGFloat] = [0]
        var headerRows = IndexSet()
        var y: CGFloat = 0
        let contentWidth = columnWidths.reduce(0, +)
        for row in preparedRows {
            var cells: [RichTableCellLayout] = []
            var layouts: [(RichElementSnapshot, RichTextLayout)] = []
            var rowHeight = style.minimumRowHeight
            for (index, cell) in row.cells.enumerated() {
                if RichTextLayoutEngine.shouldCancel { return nil }
                let width = max(
                    1,
                    columnWidths[index] - style.cellInsets.left - style.cellInsets.right
                )
                let layout = engine.layout(
                    snapshot: cell,
                    constrainedTo: CGSize(width: width, height: .greatestFiniteMagnitude)
                )
                rowHeight = max(
                    rowHeight,
                    layout.contentSize.height + style.cellInsets.top + style.cellInsets.bottom
                )
                sources.merge(layout.remoteImageSources) { existing, _ in existing }
                layouts.append((cell, layout))
            }
            rowHeight = ceil(rowHeight)
            if row.isHeader {
                headerRows.insert(cellRows.count)
            }
            var x: CGFloat = 0
            for (index, value) in layouts.enumerated() {
                let width = columnWidths[index]
                let frame = CGRect(
                    x: x + style.cellInsets.left,
                    y: y + style.cellInsets.top,
                    width: max(1, width - style.cellInsets.left - style.cellInsets.right),
                    height: max(1, rowHeight - style.cellInsets.top - style.cellInsets.bottom)
                )
                cells.append(RichTableCellLayout(
                    snapshot: value.0,
                    layout: value.1,
                    frame: frame
                ))
                x += width
            }
            cellRows.append(cells)
            y += rowHeight
            rowEdges.append(y)
        }

        var columnEdges: [CGFloat] = [0]
        for width in columnWidths {
            columnEdges.append((columnEdges.last ?? 0) + width)
        }
        return RichTableLayoutModel(
            id: id,
            rows: cellRows,
            columnEdges: columnEdges,
            rowEdges: rowEdges,
            headerRows: headerRows,
            viewportSize: CGSize(width: min(constrainedWidth, contentWidth), height: y),
            contentSize: CGSize(width: contentWidth, height: y),
            style: style,
            copyText: copyText(rows: rows),
            remoteImageSources: sources
        )
    }

    private static func snapshot(
        for cell: RichTableCellElement,
        appliesAlignment: Bool = true
    ) -> RichElementSnapshot {
        let children = !appliesAlignment || cell.alignment == .natural
            ? cell.children
            : cell.children.map { applying(cell.alignment, to: $0) }
        return RichElementSnapshot(root: RichContainerElement(
            id: "\(cell.id)/table-cell-root",
            children: children
        ))
    }

    private static func applying(_ alignment: RichTableCellAlignment, to element: RichElement) -> RichElement {
        if let anchor = element as? RichAnchorElement {
            return RichAnchorElement(
                id: anchor.id,
                attributedText: applying(alignment, to: anchor.attributedText),
                action: anchor.action,
                copyText: anchor.copyText,
                maximumNumberOfLines: anchor.maximumNumberOfLines,
                lineBreakMode: .byCharWrapping,
                display: anchor.display
            )
        }
        if let text = element as? RichTextElement {
            return RichTextElement(
                id: text.id,
                attributedText: applying(alignment, to: text.attributedText),
                copyText: text.copyText,
                maximumNumberOfLines: text.maximumNumberOfLines,
                lineBreakMode: .byCharWrapping,
                display: text.display
            )
        }
        if let container = element as? RichContainerElement {
            return container.replacingChildren(container.children.map { applying(alignment, to: $0) })
        }
        return element
    }

    private static func applying(
        _ alignment: RichTableCellAlignment,
        to text: NSAttributedString
    ) -> NSAttributedString {
        let value = NSMutableAttributedString(attributedString: text)
        let range = NSRange(location: 0, length: value.length)
        guard range.length > 0 else { return value }
        let textAlignment: NSTextAlignment
        switch alignment {
        case .natural: return value
        case .left: textAlignment = .left
        case .center: textAlignment = .center
        case .right: textAlignment = .right
        }
        var styles: [(NSRange, NSMutableParagraphStyle)] = []
        value.enumerateAttribute(.paragraphStyle, in: range) { attribute, range, _ in
            let style = (attribute as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                ?? NSMutableParagraphStyle()
            style.alignment = textAlignment
            style.lineBreakMode = .byCharWrapping
            styles.append((range, style))
        }
        for (range, style) in styles {
            value.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return value
    }

    private static func copyText(rows: [(RichTableRowElement, Bool)]) -> String {
        rows.map { row, _ in
            row.cells.map { cell in
                cell.children.map(copyText).joined()
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    private static func copyText(_ element: RichElement) -> String {
        if let code = element as? RichCodeBlockElement { return code.copyText }
        if let text = element as? RichTextElement { return text.copyText }
        if let badge = element as? RichTextBadgeElement { return badge.copyText }
        if let image = element as? RichImageElement { return image.copyText ?? "" }
        if let attachment = element as? RichAttachmentElement { return attachment.copyText ?? "" }
        return element.children.map(copyText).joined()
    }
}
