#if os(macOS)
import AppKit
#else
import UIKit
#endif

public extension RichElementSnapshot {
    init(attributedText: NSAttributedString, numberOfLines: Int = 0, lineBreakMode: NSLineBreakMode = .byWordWrapping) {
        let builder = AttributedElementBuilder(numberOfLines: numberOfLines, lineBreakMode: lineBreakMode)
        self.init(root: RichContainerElement(id: "simple-root", children: builder.makeSimpleElements(attributedText)))
    }
}

private struct AttributedElementBuilder {
    let numberOfLines: Int
    let lineBreakMode: NSLineBreakMode

    func makeSimpleElements(_ attributedText: NSAttributedString) -> [RichElement] {
        var inlineImages: [(image: RichAttributedInlineImage, range: NSRange)] = []
        attributedText.enumerateAttribute(
            RichAttributedInlineImage.attributeName,
            in: NSRange(location: 0, length: attributedText.length)
        ) { value, range, _ in
            guard let image = value as? RichAttributedInlineImage else { return }
            inlineImages.append((image, range))
        }
        guard !inlineImages.isEmpty else {
            return [makeSimpleTextElement(attributedText)]
        }

        var elements: [RichElement] = []
        var location = 0
        for (index, inlineImage) in inlineImages.enumerated() {
            if inlineImage.range.location > location {
                elements.append(makeSimpleTextElement(
                    attributedText.attributedSubstring(from: NSRange(
                        location: location,
                        length: inlineImage.range.location - location
                    )),
                    id: "simple-text-before-image-\(index)",
                    display: .inline
                ))
            }
            elements.append(inlineImage.image.element(
                id: "simple-inline-image-\(index)-\(inlineImage.image.id)",
                action: RichAction.from(attributes: attributedText.attributes(at: inlineImage.range.location, effectiveRange: nil)) ?? inlineImage.image.action
            ))
            location = NSMaxRange(inlineImage.range)
        }
        if location < attributedText.length {
            elements.append(makeSimpleTextElement(
                attributedText.attributedSubstring(from: NSRange(
                    location: location,
                    length: attributedText.length - location
                )),
                id: "simple-text-after-image",
                display: .inline
            ))
        }
        return elements
    }

    private func makeSimpleTextElement(
        _ text: NSAttributedString,
        id: String = "simple-text",
        display: RichElementDisplay = .block
    ) -> RichTextElement {
        RichTextElement(
            id: id,
            attributedText: text,
            maximumNumberOfLines: numberOfLines,
            lineBreakMode: lineBreakMode,
            display: display
        )
    }
}
