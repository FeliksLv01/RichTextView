import UIKit

package protocol RichCodeBlockHighlighter: AnyObject, Sendable {
    var theme: RichCodeBlockStyle.Theme { get }
    var font: UIFont { get }
    func presentation(for code: String, language: String, nodeID: String, streaming: Bool) -> RichCodeBlockPresentation?
}

public struct RichCodeBlockStyle: Equatable {
    /// Named themes are provided by RichTextViewHighlighting.
    public struct Theme: Hashable, Sendable {
        package let name: String
        package let makeHighlighter: @Sendable (Theme, UIFont) -> any RichCodeBlockHighlighter

        package init(name: String, makeHighlighter: @escaping @Sendable (Theme, UIFont) -> any RichCodeBlockHighlighter) {
            self.name = name
            self.makeHighlighter = makeHighlighter
        }

        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.name == rhs.name }
        public func hash(into hasher: inout Hasher) { hasher.combine(name) }
    }

    public var theme: Theme?
    public var font: UIFont
    public var textColor: UIColor
    public var backgroundColor: UIColor
    public var insets: RichContainerInsets
    public var cornerRadius: CGFloat {
        didSet { cornerRadius = max(0, cornerRadius) }
    }
    public var overflowBehavior: RichCodeBlockOverflowBehavior

    public init(
        theme: Theme? = nil,
        font: UIFont = .monospacedSystemFont(ofSize: 14, weight: .regular),
        textColor: UIColor = .label,
        backgroundColor: UIColor = .systemBackground,
        insets: RichContainerInsets = .init(top: 12, left: 16, bottom: 12, right: 16),
        cornerRadius: CGFloat = 8,
        overflowBehavior: RichCodeBlockOverflowBehavior = .wrapAndCollapse
    ) {
        self.theme = theme
        self.font = font
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.insets = insets
        self.cornerRadius = max(0, cornerRadius)
        self.overflowBehavior = overflowBehavior
    }
}
