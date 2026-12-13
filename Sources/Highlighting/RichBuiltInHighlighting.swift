import RichTextView

extension RichCodeBlockHighlighting {
    private static let themedHighlighter = RichSyntaxHighlighter(maximumCachedCodeBlocks: 64)

    public static func useBuiltIn(
        theme: RichCodeHighlightTheme = .default,
        maximumCachedCodeBlocks: Int = 64
    ) {
        register(RichBuiltInCodeBlockHighlightingPlugin(
            theme: theme,
            highlighter: RichSyntaxHighlighter(maximumCachedCodeBlocks: maximumCachedCodeBlocks)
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
