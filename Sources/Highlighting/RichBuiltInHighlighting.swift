import Foundation
import RichTextView
import SyntaxHighlightKit
#if canImport(UIKit)
import UIKit
#endif

final class RichSyntaxHighlighter: RichCodeBlockHighlighter, @unchecked Sendable {
    let theme: RichCodeBlockStyle.Theme
    let font: RichFont
    #if os(macOS)
    private let palette: MacCodePalette?
    private let memoryPressure: DispatchSourceMemoryPressure
    #else
    private let palette: HighlightPalette?
    private var memoryObserver: NSObjectProtocol?
    #endif

    private enum Key: Hashable {
        case complete(String, Data)
        case stream(String)
    }

    private struct Entry {
        let block: RichCodeBlockPresentation
        let stream: (language: String, session: HighlightStream)?
        var access: UInt64
    }

    private let queue = DispatchQueue(label: "io.github.felikslv01.rich-text-view.highlighting")
    // Share compiled grammars. Streaming sessions and rendered blocks belong to each renderer.
    private static let highlighter = try? SyntaxHighlighter()
    private let limit: Int
    private var cache: [Key: Entry] = [:]
    private var counter: UInt64 = 0

    init(theme: RichCodeBlockStyle.Theme, font: RichFont, maximumCachedCodeBlocks: Int = 64) {
        self.theme = theme
        self.font = font
        limit = max(1, maximumCachedCodeBlocks)
        #if os(macOS)
        palette = MacCodePalette(name: theme.name, font: font)
        memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
        memoryPressure.setEventHandler { [weak self] in self?.clearCache() }
        memoryPressure.activate()
        #else
        palette = HighlightPalette(rawValue: theme.name)
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in self?.clearCache() }
        }
        #endif
    }

    deinit {
        #if os(macOS)
        memoryPressure.cancel()
        #else
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
        #endif
    }

    private func clearCache() {
        cache.removeAll()
        Self.highlighter?.clearCache()
    }

    func presentation(
        for code: String,
        language: String,
        nodeID: String,
        streaming: Bool = false
    ) -> RichCodeBlockPresentation? {
        var identifier = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if identifier == "swiftlang" { identifier = "swift" }
        if identifier == "python3" { identifier = "python" }
        return queue.sync {
            guard let highlighter = Self.highlighter, let name = highlighter.canonicalLanguage(identifier), let palette else {
                cache[.stream(nodeID)] = nil
                return nil
            }
            if !streaming { cache[.stream(nodeID)] = nil }

            counter &+= 1
            let key: Key = streaming ? .stream(nodeID) : .complete(name, Data(code.utf8))
            let previous = cache[key]
            let stream: HighlightStream?
            let text: NSAttributedString?
            if streaming {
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
                    stream = highlighter.makeStream(language: name)
                }
                #if os(macOS)
                let tokens = try? stream?.append(chunk)
                text = tokens.map { palette.render(code, tokens: $0) }
                #else
                text = try? stream?.appendAttributedString(chunk, palette: palette, font: font)
                #endif
            } else {
                if let previous {
                    cache[key]?.access = counter
                    return previous.block
                }
                stream = nil
                #if os(macOS)
                text = try? palette.render(code, tokens: highlighter.tokens(for: code, language: name))
                #else
                text = try? highlighter.attributedString(for: code, language: name, palette: palette, font: font)
                #endif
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
