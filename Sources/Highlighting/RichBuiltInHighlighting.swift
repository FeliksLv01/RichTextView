import RichTextView
import TreeSitterHighlighting

extension RichCodeBlockHighlighting {
    private static let themedHighlighter = SyntaxHighlighter(maximumCachedCodeBlocks: 64)

    public static func useBuiltIn(
        theme: RichCodeHighlightTheme = .default,
        maximumCachedCodeBlocks: Int = 64
    ) {
        register(RichBuiltInCodeBlockHighlightingPlugin(
            theme: theme,
            highlighter: SyntaxHighlighter(maximumCachedCodeBlocks: maximumCachedCodeBlocks)
        ))
    }

    public static func presentation(
        for code: String,
        language: String,
        nodeID: String,
        theme: RichCodeHighlightTheme
    ) -> RichCodeBlockPresentation? {
        defer { themedHighlighter.releaseIncrementalState(for: nodeID) }
        return RichBuiltInCodeBlockHighlightingPlugin(
            theme: theme,
            highlighter: themedHighlighter
        ).codeBlockPresentation(for: code, language: language, nodeID: nodeID)
    }
}

private final class RichBuiltInCodeBlockHighlightingPlugin: RichCodeBlockHighlightingPlugin, @unchecked Sendable {
    private let theme: RichCodeHighlightTheme
    private let highlighter: SyntaxHighlighter

    init(theme: RichCodeHighlightTheme, highlighter: SyntaxHighlighter) {
        self.theme = theme
        self.highlighter = highlighter
    }

    func releaseIncrementalState(for nodeID: String) {
        highlighter.releaseIncrementalState(for: nodeID)
    }

    func codeBlockPresentation(for code: String, language: String, nodeID: String) -> RichCodeBlockPresentation? {
        guard let attributedCode = highlighter.highlight(code: code, language: language, nodeID: nodeID, theme: theme.syntaxTheme) else {
            return nil
        }
        return RichCodeBlockPresentation(
            attributedCode: attributedCode,
            backgroundColor: theme.backgroundColor,
            contentInsets: RichContainerInsets(
                top: theme.codeBlockInsets.top,
                left: theme.codeBlockInsets.left,
                bottom: theme.codeBlockInsets.bottom,
                right: theme.codeBlockInsets.right
            ),
            cornerRadius: theme.codeBlockCornerRadius
        )
    }
}
