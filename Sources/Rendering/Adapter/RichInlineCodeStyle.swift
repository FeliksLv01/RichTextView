#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct RichInlineCodeStyle: Equatable {
    public var font: RichFont
    public var backgroundColor: RichColor
    public var insets: RichEdgeInsets
    public var cornerRadius: CGFloat {
        didSet { cornerRadius = max(0, cornerRadius) }
    }
    public var borderColor: RichColor
    public var borderWidth: CGFloat {
        didSet { borderWidth = max(0, borderWidth) }
    }
    public var baselineOffset: CGFloat

    public init(
        font: RichFont = .systemFont(ofSize: 14),
        backgroundColor: RichColor = .secondarySystemBackground,
        insets: RichEdgeInsets = .init(top: 2, left: 4, bottom: 2, right: 4),
        cornerRadius: CGFloat = 4,
        borderColor: RichColor = .separator,
        borderWidth: CGFloat = 1,
        baselineOffset: CGFloat = 1
    ) {
        self.font = font
        self.backgroundColor = backgroundColor
        self.insets = insets
        self.cornerRadius = max(0, cornerRadius)
        self.borderColor = borderColor
        self.borderWidth = max(0, borderWidth)
        self.baselineOffset = baselineOffset
    }
}
