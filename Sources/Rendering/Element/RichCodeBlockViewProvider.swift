#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class RichCodeBlockViewProvider: RichAttachmentViewProvider, @unchecked Sendable {
    static let reuseIdentifier = "RichTextView.CodeBlock"

    let copyAction: RichAction
    let copyElementID: String
    let requiredHeight: CGFloat
    private let contentSize: CGSize
    private let attributedCode: NSAttributedString
    private let language: String?
    private let backgroundColor: RichColor
    private let contentInsets: RichContainerInsets
    let cornerRadius: CGFloat

    init(
        nodeID: String,
        copyAction: RichAction,
        attributedCode: NSAttributedString,
        language: String?,
        backgroundColor: RichColor,
        contentInsets: RichContainerInsets,
        cornerRadius: CGFloat
    ) {
        self.copyAction = copyAction
        copyElementID = "\(nodeID)/copy"
        self.attributedCode = NSAttributedString(attributedString: attributedCode)
        self.language = language
        self.backgroundColor = backgroundColor
        self.contentInsets = contentInsets
        self.cornerRadius = cornerRadius
        contentSize = Self.requiredContentSize(
            for: attributedCode,
            contentInsets: contentInsets
        )
        requiredHeight = contentSize.height + ((language?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? RichCodeBlockHeaderView.height : 0)
    }

    func copyRegion(in box: RichAttachmentRunBox) -> RichInteractiveRegion? {
        guard language?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return nil }
        return RichInteractiveRegion(
            action: copyAction, elementID: copyElementID, range: box.globalRange,
            rects: [RichCodeBlockHeaderView.copyFrame(in: box.contentFrame.integral)]
        )
    }

    @MainActor
    func makeView() -> RichPlatformView {
        RichCodeBlockView()
    }

    @MainActor
    func updateView(_ view: RichPlatformView) {
        guard let view = view as? RichCodeBlockView else { return }
        #if os(macOS)
        view.apply(attributedCode: attributedCode, language: language, backgroundColor: backgroundColor,
                   contentInsets: contentInsets, cornerRadius: cornerRadius, size: contentSize)
        #else
        view.apply(
            attributedCode: attributedCode,
            language: language,
            backgroundColor: backgroundColor,
            contentInsets: contentInsets,
            cornerRadius: cornerRadius
        )
        #endif
    }

    @MainActor
    func prepareForReuse(_ view: RichPlatformView) {
        (view as? RichCodeBlockView)?.prepareForReuse()
    }

    static func requiredContentSize(
        for attributedCode: NSAttributedString,
        contentInsets: RichContainerInsets
    ) -> CGSize {
        let size = RichCoreTextLayout(
            attributedText: attributedCode,
            constrainedWidth: 100_000,
            lineBreakMode: .byClipping
        )?.size ?? .zero
        return CGSize(
            width: size.width + contentInsets.left + contentInsets.right,
            height: size.height + contentInsets.top + contentInsets.bottom
        )
    }
}
