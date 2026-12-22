import Foundation
import Highlighter
import RichTextView
import UIKit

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
        themedHighlighter.presentation(for: code, language: language, theme: theme)
    }
}

private final class RichBuiltInCodeBlockHighlightingPlugin: RichCodeBlockHighlightingPlugin {
    private let theme: RichCodeHighlightTheme
    private let highlighter: RichSyntaxHighlighter

    init(theme: RichCodeHighlightTheme, highlighter: RichSyntaxHighlighter) {
        self.theme = theme
        self.highlighter = highlighter
    }

    func codeBlockPresentation(for code: String, language: String, nodeID: String) -> RichCodeBlockPresentation? {
        highlighter.presentation(for: code, language: language, theme: theme)
    }
}

private final class RichSyntaxHighlighter: @unchecked Sendable {
    private struct Key: Hashable {
        let language: String
        let theme: RichCodeHighlightTheme
        let source: Data
    }

    // Both entry points share one JS context. Theme changes, highlighting and caches
    // must use the same queue so simultaneous requests cannot swap palettes mid-call.
    private static let queue = DispatchQueue(label: "io.github.felikslv01.rich-text-view.highlighting")
    private static var engine: Highlighter?
    private let limit: Int
    private var cache: [Key: (block: RichCodeBlockPresentation, access: UInt64)] = [:]
    private var counter: UInt64 = 0
    private var memoryObserver: NSObjectProtocol?

    init(maximumCachedCodeBlocks: Int) {
        limit = max(1, maximumCachedCodeBlocks)
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in
            Self.queue.async { [weak self] in
                self?.cache.removeAll()
                Self.engine = nil
            }
        }
    }

    deinit {
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
    }

    func presentation(for code: String, language: String, theme: RichCodeHighlightTheme) -> RichCodeBlockPresentation? {
        var identifier = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if identifier == "swiftlang" { identifier = "swift" }
        if identifier == "python3" { identifier = "python" }
        guard !identifier.isEmpty else { return nil }
        return Self.queue.sync {
            let key = Key(language: identifier, theme: theme, source: Data(code.utf8))
            counter &+= 1
            if let hit = cache[key] {
                cache[key]?.access = counter
                return hit.block
            }

            if Self.engine == nil {
                Self.engine = Highlighter()
                Self.engine?.ignoreIllegals = true
            }
            guard let engine = Self.engine else { return nil }
            if engine.theme.name != theme.name {
                guard engine.availableThemes().contains(theme.name), engine.setTheme(theme.name) else { return nil }
            }
            guard let text = engine.highlight(code, as: identifier),
                  text.string.utf8.elementsEqual(code.utf8) else { return nil }

            let block = RichCodeBlockPresentation(attributedCode: text, backgroundColor: engine.theme.themeBackgroundColour)
            if cache.count >= limit, let oldest = cache.min(by: { $0.value.access < $1.value.access }) {
                cache.removeValue(forKey: oldest.key)
            }
            cache[key] = (block, counter)
            return block
        }
    }
}
