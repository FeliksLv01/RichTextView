import RichTextView

public enum RichMarkdownListKind: Sendable {
    case none
    case ordered(start: Int)
    case unordered
}

public struct RichMarkdownConversionContext: Sendable {
    public let documentID: String
    public let streaming: Bool
    public let path: [Int]
    public let textStyle: RichTextStyle
    public let listKind: RichMarkdownListKind
    public let listLevel: Int
    public let tableColumnAlignments: [RichTableCellAlignment]

    public init(
        documentID: String,
        path: [Int] = [],
        streaming: Bool = false,
        textStyle: RichTextStyle = RichTextStyle(),
        listKind: RichMarkdownListKind = .none,
        listLevel: Int = 0,
        tableColumnAlignments: [RichTableCellAlignment] = []
    ) {
        self.documentID = documentID
        self.path = path
        self.streaming = streaming
        self.textStyle = textStyle
        self.listKind = listKind
        self.listLevel = listLevel
        self.tableColumnAlignments = tableColumnAlignments
    }

    public var nodeID: String {
        path.isEmpty ? documentID : "\(documentID)/\(path.map(String.init).joined(separator: "/"))"
    }

    public func appendingPath(_ index: Int) -> Self {
        Self(
            documentID: documentID,
            path: path + [index],
            streaming: streaming,
            textStyle: textStyle,
            listKind: listKind,
            listLevel: listLevel,
            tableColumnAlignments: tableColumnAlignments
        )
    }

    public func replacing(
        textStyle: RichTextStyle? = nil,
        listKind: RichMarkdownListKind? = nil,
        listLevel: Int? = nil,
        tableColumnAlignments: [RichTableCellAlignment]? = nil
    ) -> Self {
        Self(
            documentID: documentID,
            path: path,
            streaming: streaming,
            textStyle: textStyle ?? self.textStyle,
            listKind: listKind ?? self.listKind,
            listLevel: listLevel ?? self.listLevel,
            tableColumnAlignments: tableColumnAlignments ?? self.tableColumnAlignments
        )
    }
}

public protocol RichMarkdownNodeConverting {
    var kind: RichMarkdownNode.Kind { get }

    func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext

    func convert(
        _ markup: RichMarkdownNode,
        children: [RichContentNode],
        context: RichMarkdownConversionContext
    ) -> [RichContentNode]
}

public extension RichMarkdownNodeConverting {
    func contextForChildren(
        of markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> RichMarkdownConversionContext {
        context
    }
}

public protocol RichMarkdownHTMLResolving: Sendable {
    func resolve(
        literal: String,
        isBlock: Bool,
        context: RichMarkdownConversionContext
    ) -> [RichContentNode]?
}
