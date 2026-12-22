import Foundation
import RichTextView
import SyntaxHighlightKit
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

private final class RichBuiltInCodeBlockHighlightingPlugin: RichStreamingCodeBlockHighlightingPlugin {
    private let theme: RichCodeHighlightTheme
    private let highlighter: RichSyntaxHighlighter

    init(theme: RichCodeHighlightTheme, highlighter: RichSyntaxHighlighter) {
        self.theme = theme
        self.highlighter = highlighter
    }

    func codeBlockPresentation(for code: String, language: String, nodeID: String) -> RichCodeBlockPresentation? {
        highlighter.presentation(for: code, language: language, theme: theme)
    }

    func streamingPresentation(for code: String, language: String, nodeID: String) -> RichCodeBlockPresentation? {
        highlighter.presentation(for: code, language: language, theme: theme, streamID: nodeID)
    }

    func releaseIncrementalState(for nodeID: String) {
        highlighter.releaseIncrementalState(for: nodeID)
    }
}

private final class RichSyntaxHighlighter: @unchecked Sendable {
    private enum Key: Hashable {
        case complete(String, HighlightPalette, Data)
        case stream(String)
    }

    private struct Entry {
        let block: RichCodeBlockPresentation
        let stream: (language: String, session: HighlightStream)?
        var access: UInt64
    }

    private let queue = DispatchQueue(label: "io.github.felikslv01.rich-text-view.highlighting")
    private let engine = try? NativeHighlighter()
    private let font = UIFont(name: "Courier", size: 14) ?? .monospacedSystemFont(ofSize: 14, weight: .regular)
    private let limit: Int
    private var cache: [Key: Entry] = [:]
    private var counter: UInt64 = 0
    private var memoryObserver: NSObjectProtocol?

    init(maximumCachedCodeBlocks: Int) {
        limit = max(1, maximumCachedCodeBlocks)
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in
                self?.cache.removeAll()
                self?.engine?.clearCache()
            }
        }
    }

    deinit {
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
    }

    func releaseIncrementalState(for nodeID: String) {
        queue.sync { cache[.stream(nodeID)] = nil }
    }

    func presentation(
        for code: String,
        language: String,
        theme: RichCodeHighlightTheme,
        streamID: String? = nil
    ) -> RichCodeBlockPresentation? {
        var identifier = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if identifier == "swiftlang" { identifier = "swift" }
        if identifier == "python3" { identifier = "python" }
        guard let engine, let name = engine.canonicalLanguage(identifier),
              let palette = HighlightPalette(rawValue: theme.name) else {
            if let streamID { releaseIncrementalState(for: streamID) }
            return nil
        }

        return queue.sync {
            counter &+= 1
            // A plugin has one fixed palette. Keep only the latest prefix for each open node.
            let key = streamID.map(Key.stream) ?? .complete(name, palette, Data(code.utf8))
            let previous = cache[key]
            let stream: HighlightStream?
            let text: NSAttributedString?
            if streamID != nil {
                let chunk: String
                if let previous, let active = previous.stream, active.language == name,
                   code.utf8.starts(with: previous.block.attributedCode.string.utf8) {
                    let count = previous.block.attributedCode.string.utf8.count
                    if code.utf8.count == count {
                        cache[key]?.access = counter
                        return previous.block
                    }
                    // A new scalar can extend the last grapheme of the previous snapshot.
                    chunk = String(decoding: code.utf8.dropFirst(count), as: UTF8.self)
                    stream = active.session
                } else {
                    chunk = code
                    stream = HighlightStream(engine: engine, language: name)
                }
                text = try? stream?.appendAttributedString(chunk, palette: palette, font: font)
            } else {
                if let previous {
                    cache[key]?.access = counter
                    return previous.block
                }
                stream = nil
                text = try? engine.attributedString(for: code, language: name, palette: palette, font: font)
            }

            guard let text, text.string.utf8.elementsEqual(code.utf8) else {
                cache[key] = nil
                return nil
            }
            let block = RichCodeBlockPresentation(attributedCode: text, backgroundColor: palette.backgroundColor)
            cache[key] = Entry(block: block, stream: stream.map { (name, $0) }, access: counter)
            if cache.count > limit, let oldest = cache.min(by: { $0.value.access < $1.value.access }) {
                cache.removeValue(forKey: oldest.key)
            }
            return block
        }
    }
}
