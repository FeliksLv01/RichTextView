#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class RichTableSectionElement: RichElement, @unchecked Sendable {
    let isHeader: Bool
    let rows: [RichTableRowElement]

    init(id: String, isHeader: Bool, rows: [RichTableRowElement]) {
        self.isHeader = isHeader
        self.rows = rows
        super.init(id: id, display: .block)
    }
}

final class RichTableRowElement: RichElement, @unchecked Sendable {
    let cells: [RichTableCellElement]

    init(id: String, cells: [RichTableCellElement]) {
        self.cells = cells
        super.init(id: id, display: .block)
    }
}

final class RichTableCellElement: RichElement, @unchecked Sendable {
    let alignment: RichTableCellAlignment
    private let storedChildren: [RichElement]
    override var children: [RichElement] { storedChildren }

    init(
        id: String,
        alignment: RichTableCellAlignment,
        children: [RichElement]
    ) {
        self.alignment = alignment
        storedChildren = children
        super.init(id: id, display: .block)
    }
}

public final class RichTableElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.table
    public init() {}

    public func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement? {
        let sectionRows = children.compactMap { section -> [(RichTableRowElement, Bool)]? in
            guard let section = section as? RichTableSectionElement else { return nil }
            return section.rows.map { ($0, section.isHeader) }
        }.flatMap { $0 }
        let directRows = children.compactMap { ($0 as? RichTableRowElement).map { ($0, false) } }
        let rows = sectionRows + directRows
        guard rows.contains(where: { !$0.0.cells.isEmpty }) else { return nil }
        return RichTableElement(id: node.id, rows: rows, style: context.configuration.tableStyle)
    }
}

final class RichTableElement: RichElement, @unchecked Sendable {
    let rows: [(RichTableRowElement, Bool)]
    let style: RichTableStyle
    private let lock = NSLock()
    private weak var lastEngine: RichTextLayoutEngine?
    private weak var lastAttachment: RichAttachmentElement?
    private var lastWidth: CGFloat = 0

    init(id: String, rows: [(RichTableRowElement, Bool)], style: RichTableStyle) {
        self.rows = rows
        self.style = style
        super.init(id: id, display: .block)
    }

    func resolve(width: CGFloat, engine: RichTextLayoutEngine) -> RichAttachmentElement? {
        if let cached = lock.withLock({ lastEngine === engine && lastWidth == width ? lastAttachment : nil }) {
            return cached
        }
        guard let model = RichTableLayoutBuilder.make(
            id: id, rows: rows, constrainedWidth: width, style: style, engine: engine
        ), !RichTextLayoutEngine.shouldCancel else { return nil }
        let attachment = RichAttachmentElement(
            id: id,
            metrics: RichAttachmentMetrics(size: model.viewportSize, verticalAlignment: .top),
            reuseIdentifier: RichTableViewProvider.reuseIdentifier,
            provider: RichTableViewProvider(model: model),
            copyText: model.copyText,
            isSelectable: true,
            display: .block
        )
        lock.withLock {
            lastWidth = width
            lastEngine = engine
            lastAttachment = attachment
        }
        return attachment
    }
}

public final class RichTableHeadElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.tableHead
    public init() {}

    public func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement? {
        var rows = children.compactMap { $0 as? RichTableRowElement }
        let directCells = children.compactMap { $0 as? RichTableCellElement }
        if rows.isEmpty, !directCells.isEmpty {
            rows = [RichTableRowElement(
                id: "\(node.id)/row",
                cells: directCells
            )]
        }
        return RichTableSectionElement(
            id: node.id,
            isHeader: true,
            rows: rows
        )
    }
}

public final class RichTableBodyElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.tableBody
    public init() {}

    public func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement? {
        RichTableSectionElement(
            id: node.id,
            isHeader: false,
            rows: children.compactMap { $0 as? RichTableRowElement }
        )
    }
}

public final class RichTableRowElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.tableRow
    public init() {}

    public func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement? {
        RichTableRowElement(
            id: node.id,
            cells: children.compactMap { $0 as? RichTableCellElement }
        )
    }
}

public final class RichTableCellElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.tableCell
    public init() {}

    public func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement? {
        RichTableCellElement(
            id: node.id,
            alignment: node.content(as: RichTableCellContent.self)?.alignment ?? .natural,
            children: children
        )
    }
}
