import CoreGraphics
import Foundation
import MarkdownSyntax
import RichTextView

public extension RichTextView {
    /// Parses Markdown into a ``RichContentDocument`` and displays it immediately.
    @discardableResult
    func setMarkdown(
        _ markdown: String,
        documentID: String = "markdown",
        imageSize: CGSize = RichMarkdownParser.defaultImageSize,
        configuration: RichContentRenderingConfiguration = .standard,
        resolver: (any RichContentPresentationResolving)? = nil,
        registry: RichContentElementBuilderRegistry? = nil,
        markdownOptions: MarkdownOptions = .standard
    ) -> RichMarkdownParseResult {
        let result = RichMarkdownParser(imageSize: imageSize).parse(
            markdown,
            documentID: documentID,
            options: markdownOptions
        )
        setContent(result.document, configuration: configuration, resolver: resolver, registry: registry)
        return result
    }

    /// Creates a streaming Markdown session bound to this view.
    ///
    /// Retain the returned session for the lifetime of the stream, feed chunks via
    /// ``RichMarkdownStreamSession/append(_:)``, and call ``RichMarkdownStreamSession/finish(_:)``
    /// when the stream ends.
    func makeMarkdownStream(
        options: RichMarkdownStreamOptions = .init(),
        onUpdate: ((RichMarkdownStreamUpdate) -> Void)? = nil
    ) -> RichMarkdownStreamSession {
        RichMarkdownStreamSession(view: self, options: options, onUpdate: onUpdate)
    }

    /// Convenience overload for creating an immediate or typewriter-paced Markdown stream.
    func makeMarkdownStream(
        paced: Bool,
        documentID: String = UUID().uuidString,
        imageSize: CGSize = RichMarkdownParser.defaultImageSize,
        configuration: RichContentRenderingConfiguration = .standard,
        resolver: (any RichContentPresentationResolving)? = nil,
        registry: RichContentElementBuilderRegistry? = nil,
        onUpdate: ((RichMarkdownStreamUpdate) -> Void)? = nil,
        markdownOptions: MarkdownOptions = .standard
    ) -> RichMarkdownStreamSession {
        RichMarkdownStreamSession(
            view: self,
            options: RichMarkdownStreamOptions(
                documentID: documentID,
                imageSize: imageSize,
                renderingConfiguration: configuration,
                resolver: resolver,
                registry: registry,
                pacing: paced ? .typewriter() : .immediate,
                markdownOptions: markdownOptions
            ),
            onUpdate: onUpdate
        )
    }
}
