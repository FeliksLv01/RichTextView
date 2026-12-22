import TreeSitterHighlighting
import UIKit

public typealias RichCodeHighlightTokenStyle = HighlightTokenStyle
public typealias RichCodeHighlightThemePreset = HighlightThemePreset

/// Adds code block geometry to a standalone syntax theme.
public struct RichCodeHighlightTheme {
    let syntaxTheme: HighlightTheme
    public let codeBlockInsets: UIEdgeInsets
    public let codeBlockCornerRadius: CGFloat

    public var font: UIFont { syntaxTheme.font }
    public var lineHeight: CGFloat { syntaxTheme.lineHeight }
    public var textColor: UIColor { syntaxTheme.textColor }
    public var backgroundColor: UIColor { syntaxTheme.backgroundColor }
    public var tokenStyles: [String: RichCodeHighlightTokenStyle] { syntaxTheme.tokenStyles }

    public init(
        syntaxTheme: HighlightTheme,
        codeBlockInsets: UIEdgeInsets = UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16),
        codeBlockCornerRadius: CGFloat = 8
    ) {
        self.syntaxTheme = syntaxTheme
        self.codeBlockInsets = codeBlockInsets
        self.codeBlockCornerRadius = codeBlockCornerRadius
    }

    public init(
        font: UIFont,
        lineHeight: CGFloat,
        textColor: UIColor,
        backgroundColor: UIColor,
        codeBlockInsets: UIEdgeInsets = UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16),
        codeBlockCornerRadius: CGFloat = 8,
        tokenStyles: [String: RichCodeHighlightTokenStyle]
    ) {
        self.init(
            syntaxTheme: HighlightTheme(
                font: font, lineHeight: lineHeight, textColor: textColor,
                backgroundColor: backgroundColor, tokenStyles: tokenStyles
            ),
            codeBlockInsets: codeBlockInsets,
            codeBlockCornerRadius: codeBlockCornerRadius
        )
    }

    public static var `default`: Self { .github }
    public static let github = Self(syntaxTheme: .github)
    public static let xcode = Self(syntaxTheme: .xcode)
    public static let monokai = Self(syntaxTheme: .monokai)
    public static let dracula = Self(syntaxTheme: .dracula)
    public static let highlightJS = Self(syntaxTheme: .highlightJS)

    public static func preset(_ preset: RichCodeHighlightThemePreset) -> Self {
        Self(syntaxTheme: .preset(preset))
    }
}
