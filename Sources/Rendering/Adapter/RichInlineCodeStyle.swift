import UIKit

public struct RichInlineCodeStyle: Equatable {
    public var font: UIFont
    public var backgroundColor: UIColor
    public var insets: UIEdgeInsets
    public var cornerRadius: CGFloat {
        didSet { cornerRadius = max(0, cornerRadius) }
    }
    public var borderColor: UIColor
    public var borderWidth: CGFloat {
        didSet { borderWidth = max(0, borderWidth) }
    }
    public var baselineOffset: CGFloat

    public init(
        font: UIFont = .systemFont(ofSize: 14),
        backgroundColor: UIColor = .secondarySystemBackground,
        insets: UIEdgeInsets = .init(top: 2, left: 4, bottom: 2, right: 4),
        cornerRadius: CGFloat = 4,
        borderColor: UIColor = .separator,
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
