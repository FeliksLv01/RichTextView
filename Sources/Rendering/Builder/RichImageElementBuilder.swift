#if os(macOS)
import AppKit
#else
import UIKit
#endif

public final class RichImageElementBuilder: RichContentElementBuilding {
    public let inputs = false
    public let nodeType = RichContentNodeType.image

    public init() {}

    public func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement? {
        guard let content = node.content(as: RichImageContent.self) else { return nil }
        let source = content.isPlaceholder
            ? RichImageSource(identifier: node.id, image: RichPlatform.symbol("photo"))
            : context.resolver?.imageSource(for: node, content: content)
        guard let source else {
            let fallback = content.title.isEmpty ? content.source : content.title
            var attributes: [NSAttributedString.Key: Any] = [
                .font: context.configuration.font,
                .foregroundColor: context.configuration.secondaryTextColor,
                .paragraphStyle: richParagraphStyle(context.configuration)
            ]
            attributes[.richAction] = node.action
            return RichTextElement(id: node.id, attributedText: NSAttributedString(string: fallback, attributes: attributes))
        }
        return RichImageElement(
            id: node.id,
            source: source,
            size: content.size,
            font: context.configuration.font,
            copyText: content.title,
            accessibilityLabel: content.title,
            action: node.action
        )
    }
}
