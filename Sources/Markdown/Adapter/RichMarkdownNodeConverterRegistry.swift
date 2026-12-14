import CoreGraphics
import RichTextView

public struct RichMarkdownNodeConverterRegistry {
    private let convertersByKind: [RichMarkdownNode.Kind: any RichMarkdownNodeConverting]

    public init(converters: [any RichMarkdownNodeConverting]) {
        var values: [RichMarkdownNode.Kind: any RichMarkdownNodeConverting] = [:]
        for converter in converters {
            let key = converter.kind
            precondition(values[key] == nil, "Duplicate Markdown converter: \(converter.kind)")
            values[key] = converter
        }
        convertersByKind = values
    }

    public func converter(for markup: RichMarkdownNode) -> (any RichMarkdownNodeConverting)? {
        convertersByKind[markup.kind]
    }

    public func registering(_ converter: any RichMarkdownNodeConverting) -> Self {
        let key = converter.kind
        precondition(convertersByKind[key] == nil, "Duplicate Markdown converter: \(converter.kind)")
        return Self(converters: Array(convertersByKind.values) + [converter])
    }

    public func replacing(_ converter: any RichMarkdownNodeConverting) -> Self {
        let key = converter.kind
        precondition(convertersByKind[key] != nil, "No Markdown converter to replace: \(converter.kind)")
        var values = convertersByKind
        values[key] = converter
        return Self(converters: Array(values.values))
    }
}

public extension RichMarkdownNodeConverterRegistry {
    static func standard(
        htmlResolver: (any RichMarkdownHTMLResolving)? = nil,
        imageSize: CGSize = RichMarkdownParser.defaultImageSize
    ) -> RichMarkdownNodeConverterRegistry {
        RichMarkdownNodeConverterRegistry(converters: [
            RichMarkdownDocumentConverter(),
            RichMarkdownParagraphConverter(),
            RichMarkdownHeadingConverter(),
            RichMarkdownTextConverter(),
            RichMarkdownStrongConverter(),
            RichMarkdownEmphasisConverter(),
            RichMarkdownStrikethroughConverter(),
            RichMarkdownInlineCodeConverter(),
            RichMarkdownInlineMathConverter(),
            RichMarkdownSoftBreakConverter(),
            RichMarkdownLineBreakConverter(),
            RichMarkdownLinkConverter(),
            RichMarkdownImageConverter(imageSize: imageSize),
            RichMarkdownOrderedListConverter(),
            RichMarkdownUnorderedListConverter(),
            RichMarkdownListItemConverter(),
            RichMarkdownBlockQuoteConverter(),
            RichMarkdownCodeBlockConverter(),
            RichMarkdownMathBlockConverter(),
            RichMarkdownThematicBreakConverter(),
            RichMarkdownTableConverter(),
            RichMarkdownTableHeadConverter(),
            RichMarkdownTableBodyConverter(),
            RichMarkdownTableRowConverter(),
            RichMarkdownTableCellConverter(),
            RichMarkdownInlineHTMLConverter(resolver: htmlResolver),
            RichMarkdownHTMLBlockConverter(resolver: htmlResolver)
        ])
    }
}
