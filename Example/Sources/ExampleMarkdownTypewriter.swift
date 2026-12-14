import RichTextView
import RichTextViewMarkdown
import UIKit

@MainActor
final class ExampleMarkdownTypewriter {
    struct Update: Sendable {
        let frame: RichContentRevealResult
        let layout: RichTextLayout
        let isComplete: Bool
        let knowsTotal: Bool
    }

    private let source: String
    private let live: Bool
    private let mathReplay: Bool
    private let context: () -> (CGFloat, UITraitCollection)
    private let onUpdate: (Update) -> Void
    private var playback: Playback?
    private var displayLink: CADisplayLink?
    private var task: Task<Void, Never>?

    init(source: String? = nil, live: Bool = false,
         context: @escaping () -> (CGFloat, UITraitCollection), onUpdate: @escaping (Update) -> Void) {
        self.source = source ?? Self.markdownChunks.joined(separator: "\n\n")
        self.live = live
        self.mathReplay = source != nil
        self.context = context
        self.onUpdate = onUpdate
    }

    func start() {
        stop()
        playback = Playback(source: source, live: live, mathReplay: mathReplay)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard task == nil, let playback else { return }
        let (width, traits) = context()
        guard width > 0 else { return }
        let now = link.targetTimestamp
        task = Task { [weak self] in
            let update = await playback.prepare(at: now, width: width, traits: traits)
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            guard let update else { return }
            let current = self.context()
            guard current.0 == width, current.1 == traits else { return }
            self.onUpdate(update)
            if update.isComplete { self.stop() }
        }
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        task?.cancel()
        task = nil
        playback = nil
    }

    // Only one preparation runs at a time. If a frame takes longer than a
    // display refresh, the next tick samples elapsed time instead of queueing work.
    private actor Playback {
        private var incoming: Substring
        private let live: Bool
        private var stream = RichMarkdownStream(documentID: "streaming-example", imageSize: CGSize(width: 28, height: 28))
        private var writer: RichContentTypewriter
        private let renderer = RichContentRenderer()
        private let engine = RichTextLayoutEngine.IncrementalSession()
        private let resolver = ExampleContentResolver()
        private var lastFrame: RichContentRevealResult?
        private var lastWidth: CGFloat = 0
        private var lastTraits: UITraitCollection?

        init(source: String, live: Bool, mathReplay: Bool) {
            incoming = source[...]
            self.live = live
            writer = RichContentTypewriter(revealsMathSource: mathReplay)
        }

        private func refill() {
            // Simulate packets, with a small buffer measured in visible units.
            // More source is available immediately when a packet only grows a URL.
            while !incoming.isEmpty, writer.bufferedUnitCount < 8, !Task.isCancelled {
                let chunk = live ? incoming.prefix(12) : incoming
                incoming = incoming[chunk.endIndex...]
                let update = stream.append(String(chunk), isFinal: incoming.isEmpty)
                writer.receive(update.document, replaceFrom: update.replaceFrom, isFinal: incoming.isEmpty)
            }
        }

        func prepare(at time: TimeInterval, width: CGFloat, traits: UITraitCollection) -> Update? {
            refill()
            if let next = writer.frame(at: time) {
                lastFrame = next
            } else if lastWidth == width && lastTraits == traits {
                return nil
            }
            guard let frame = lastFrame, !Task.isCancelled else { return nil }
            lastWidth = width
            lastTraits = traits
            var layout: RichTextLayout?
            traits.performAsCurrent {
                let snapshot = renderer.render(document: frame.document, constrainedWidth: width,
                    configuration: ExampleCase.renderingConfiguration, resolver: resolver,
                    streaming: !writer.isComplete).snapshot
                layout = engine.layout(snapshot: snapshot,
                    constrainedTo: CGSize(width: width, height: .greatestFiniteMagnitude))
            }
            guard let layout else { return nil }
            return Update(frame: frame, layout: layout, isComplete: writer.isComplete, knowsTotal: incoming.isEmpty)
        }
    }

    private static let markdownChunks = [
        """
        # Streaming answer

        Open the [RichTextView project](https://github.com/FeliksLv01/RichTextView) or look for the ![GitHub](https://github.githubassets.com/images/modules/logos_page/GitHub-Mark.png) icon.

        Try `let message = "[text](url)"` with **bold**, *italic*, ~~removed~~ and \\(E = mc^2\\).

        """,
        """
        ```swift
        let link = "[literal](url)"
        let update = stream.append(chunk)
        richTextView.setContent(update.document)
        ```

        - **First** item
        - Second item with `inline code`

        > This quote grows one character at a time without replacing the whole view.

        """,
        """
        | Layer | Responsibility | Result |
        | :-- | :-- | --: |
        | Parser | Parse semantic nodes | Stable IDs |
        | Layout | Reuse unchanged runs | Less work |
        | Display | Preserve the previous bitmap | No flash |

        """,
        """
        $$
        x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}
        $$

        The final document uses the original Markdown.
        """
    ]
}
