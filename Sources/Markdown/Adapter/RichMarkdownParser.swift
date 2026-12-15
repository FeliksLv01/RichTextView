import Foundation
import CoreGraphics
import MarkdownSyntax
import RichTextView

public struct RichMarkdownParseResult: Sendable {
    public let document: RichContentDocument
    public let plainText: String
    public let visibleUnitCount: Int

    public init(document: RichContentDocument, plainText: String, visibleUnitCount: Int) {
        self.document = document
        self.plainText = plainText
        self.visibleUnitCount = visibleUnitCount
    }
}

public struct RichMarkdownParser {
    public static let defaultImageSize = CGSize(width: 24, height: 24)

    private let registry: RichMarkdownNodeConverterRegistry
    private let revealProjector = RichContentDocumentRevealProjector()

    public init(imageSize: CGSize = RichMarkdownParser.defaultImageSize) {
        registry = .standard(imageSize: imageSize)
    }

    public init(registry: RichMarkdownNodeConverterRegistry) {
        self.registry = registry
    }

    public func parse(
        _ source: String,
        documentID: String = "markdown",
        previousDocument: RichContentDocument? = nil,
        streaming: Bool = false,
        options: MarkdownOptions = .standard
    ) -> RichMarkdownParseResult {
        parse(MarkdownDocument(parsing: source, options: options), documentID: documentID,
              previousDocument: previousDocument, streaming: streaming)
    }

    public func parse(
        _ markup: MarkdownDocument,
        documentID: String = "markdown",
        previousDocument: RichContentDocument? = nil,
        streaming: Bool = false
    ) -> RichMarkdownParseResult {
        let context = RichMarkdownConversionContext(documentID: documentID, streaming: streaming)
        let nodes = convert(.document(markup), context: context)
        let root = nodes.first(where: { $0.type == .root })
            ?? RichContentNode(id: documentID, type: .root, children: nodes)
        let document = RichContentDocument(root: root)
        return RichMarkdownParseResult(
            document: document,
            plainText: document.plainText,
            visibleUnitCount: revealProjector.unitCount(in: document)
        )
    }

    func convert(
        _ markup: RichMarkdownNode,
        context: RichMarkdownConversionContext
    ) -> [RichContentNode] {
        let converter = registry.converter(for: markup)
        let childContext = converter?.contextForChildren(of: markup, context: context) ?? context
        var children: [RichContentNode] = []
        var index = 0
        markup.forEachChild { child in
            children.append(contentsOf: convert(child, context: childContext.appendingPath(index)))
            index += 1
        }
        return converter?.convert(markup, children: children, context: context) ?? children
    }
}
