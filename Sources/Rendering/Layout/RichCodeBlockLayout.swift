import UIKit

final class RichCodeBlockElement: RichElement, @unchecked Sendable {
    private let maximumVisibleLines = 15
    let textID: String
    let code: String
    let copyText: String
    let attributedCode: NSAttributedString
    let language: String
    let isStreaming: Bool
    let overflowBehavior: RichCodeBlockOverflowBehavior
    let insets: RichContainerInsets
    let backgroundColor: UIColor
    let textColor: UIColor
    let cornerRadius: CGFloat
    let action: RichAction?
    let copyAction: RichAction

    init(
        id: String,
        textID: String,
        code: String,
        copyText: String,
        attributedCode: NSAttributedString,
        content: RichCodeBlockContent,
        action: RichAction?,
        presentation: RichCodeBlockPresentation?,
        configuration: RichContentRenderingConfiguration
    ) {
        self.textID = textID
        self.code = code
        self.copyText = copyText
        self.attributedCode = NSAttributedString(attributedString: attributedCode)
        language = content.language
        isStreaming = content.isStreaming
        overflowBehavior = configuration.codeBlockOverflowBehavior
        insets = presentation?.contentInsets ?? configuration.codeBlockInsets
        backgroundColor = presentation?.backgroundColor ?? configuration.codeBlockBackgroundColor
        textColor = configuration.codeBlockTextColor
        cornerRadius = presentation?.cornerRadius ?? configuration.codeBlockCornerRadius
        self.action = action
        copyAction = action ?? RichAction(.copyCode(nodeID: id))
        super.init(id: id, display: .block)
    }

    func resolve(width: CGFloat) -> RichContainerElement {
        if overflowBehavior == .horizontalScroll {
            let provider = RichCodeBlockViewProvider(
                nodeID: id,
                copyAction: copyAction,
                attributedCode: attributedCode,
                language: language,
                backgroundColor: backgroundColor,
                contentInsets: insets,
                cornerRadius: cornerRadius
            )
            return RichContainerElement(
                codeBlockID: id,
                code: copyText,
                children: [RichAttachmentElement(
                    id: textID,
                    metrics: RichAttachmentMetrics(
                        size: CGSize(width: width, height: provider.requiredHeight),
                        verticalAlignment: .top
                    ),
                    reuseIdentifier: RichCodeBlockViewProvider.reuseIdentifier,
                    provider: provider,
                    copyText: code,
                    isSelectable: true,
                    display: .block
                )]
            )
        }
        let availableWidth = max(1, width - insets.left - insets.right)
        let fullLayout = RichCoreTextLayout(
            attributedText: attributedCode,
            constrainedWidth: availableWidth,
            lineBreakMode: .byCharWrapping
        )
        let overflows = (fullLayout?.lines.count ?? 0) > maximumVisibleLines
        let visibleCode: NSAttributedString
        if isStreaming, overflows, let fullLayout {
            visibleCode = trailingLines(in: attributedCode, layout: fullLayout)
        } else {
            visibleCode = attributedCode
        }
        var codeElements: [RichElement] = []
        let language = self.language.trimmingCharacters(in: .whitespacesAndNewlines)
        codeElements.append(RichTextElement(
            id: textID,
            attributedText: visibleCode,
            copyText: code,
            maximumNumberOfLines: maximumVisibleLines,
            lineBreakMode: .byCharWrapping,
            display: .block
        ))
        if overflows, !isStreaming {
            codeElements.append(RichVerticalGradientElement(
                id: "\(id)/fade",
                topColor: backgroundColor.withAlphaComponent(0),
                bottomColor: backgroundColor,
                extent: 28
            ))
            let footerStyle = NSMutableParagraphStyle()
            footerStyle.alignment = .center
            footerStyle.minimumLineHeight = 28
            footerStyle.maximumLineHeight = 28
            let viewAll = RichAnchorElement(
                id: "\(id)/view-all",
                attributedText: NSAttributedString(
                    string: localizedString("rich_code_view_full"),
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                        .foregroundColor: textColor.withAlphaComponent(0.9),
                        .paragraphStyle: footerStyle
                    ]
                ),
                action: action ?? RichAction(.codeBlock(nodeID: id)),
                copyText: "",
                display: .block
            )
            viewAll.isTextSelectable = false
            codeElements.append(viewAll)
        }
        var elements: [RichElement] = []
        if !language.isEmpty {
            elements.append(codeHeader(
                nodeID: id,
                action: copyAction,
                language: language,
                width: width,
                textColor: textColor,
                cornerRadius: cornerRadius
            ))
            elements.append(RichDividerElement(
                id: "\(id)/header-divider",
                color: textColor.withAlphaComponent(0.14),
                lineHeight: 1,
                extent: 1
            ))
        }
        elements.append(RichContainerElement(
            id: "\(id)/body",
            children: codeElements,
            contentInsets: insets
        ))
        return RichContainerElement(
            codeBlockID: id,
            code: copyText,
            children: elements,
            decoration: .borderedBackground(
                color: backgroundColor,
                cornerRadius: cornerRadius,
                borderColor: textColor.withAlphaComponent(0.14),
                borderWidth: 1
            )
        )
    }

    private func trailingLines(
        in attributedCode: NSAttributedString,
        layout: RichCoreTextLayout
    ) -> NSAttributedString {
        guard let first = layout.lines.suffix(maximumVisibleLines).first else { return attributedCode }
        return attributedCode.attributedSubstring(from: NSRange(
            location: first.range.location,
            length: attributedCode.length - first.range.location
        ))
    }

    private func codeHeader(
        nodeID: String,
        action: RichAction,
        language: String,
        width: CGFloat,
        textColor: UIColor,
        cornerRadius: CGFloat
    ) -> RichContainerElement {
        let font = UIFont.systemFont(ofSize: 13, weight: .medium)
        let insets = RichContainerInsets(left: 16, right: 4)
        let contentWidth = max(1, width - insets.left - insets.right)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 30
        style.maximumLineHeight = 30
        style.lineBreakMode = .byClipping
        style.tabStops = [NSTextTab(textAlignment: .right, location: max(0, contentWidth - 10))]
        let label = RichTextElement(
            id: "\(nodeID)/language",
            attributedText: NSAttributedString(
                string: language.prefix(1).uppercased() + language.dropFirst() + "\t",
                attributes: [
                    .font: font,
                    .foregroundColor: textColor,
                    .paragraphStyle: style
                ]
            ),
            copyText: ""
        )
        let icon = UIImage(
            systemName: "doc.on.doc",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .regular)
        )
        let copy = RichImageElement(
            id: "\(nodeID)/copy",
            source: RichImageSource(identifier: "\(nodeID)/copy-icon", image: icon),
            size: CGSize(width: 24, height: 24),
            font: font,
            tintColor: textColor.withAlphaComponent(0.7),
            copyText: "",
            accessibilityLabel: "Copy",
            action: action
        )
        let header = RichContainerElement(
            id: "\(nodeID)/header",
            children: [label, copy],
            contentInsets: insets,
            decoration: .topRoundedBackground(
                color: textColor.withAlphaComponent(0.08),
                cornerRadius: cornerRadius
            )
        )
        header.isTextSelectable = false
        return header
    }

    private func localizedString(_ key: String) -> String {
        let resourceBundle = Bundle.module
        let localization = Bundle.preferredLocalizations(
            from: resourceBundle.localizations,
            forPreferences: Locale.preferredLanguages
        ).first
        guard let localization,
              let path = resourceBundle.path(forResource: localization, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return resourceBundle.localizedString(forKey: key, value: key, table: nil)
        }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
