import RichTextView
import RichTextViewHighlighting
import RichTextViewMarkdown
import UIKit

enum ExampleCase: String, CaseIterable {
    case string
    case attributedImageMix
    case nodeTree
    case table
    case markdownSelection
    case math
    case markdownStreaming
    case longDocument
    case liveMarkdown
    case codeHighlighting

    var isTypewriter: Bool { self == .markdownStreaming || self == .liveMarkdown }

    var title: String {
        switch self {
        case .codeHighlighting: "Syntax highlighting"
        case .longDocument: "Long Document (20+ Screens)"
        case .math: "LaTeX formulas"
        case .string: "String and actions"
        case .attributedImageMix: "Attributed image and text"
        case .nodeTree: "Complex unified node tree"
        case .table: "Scrollable rich table"
        case .markdownSelection: "Markdown with selection"
        case .liveMarkdown: "Live Markdown stream"
        case .markdownStreaming: "Streaming Markdown typewriter"
        }
    }

    var summary: String {
        switch self {
        case .codeHighlighting: "Ten languages with the highlight.js palette"
        case .longDocument: "48 field notes with wide measurement tables and selectable Swift code"
        case .math: "Inline math, fractions, cases, matrices, and boxed answers"
        case .string: "Multiline text, truncation, and tappable ranges"
        case .attributedImageMix: "Styled runs and inline images in NSAttributedString"
        case .nodeTree: "Heading, mention, link, image, quote, list, and emoji"
        case .table: "Rich cells, column alignment, selection, and horizontal scrolling"
        case .markdownSelection: "Rich Markdown normalized into selectable nodes"
        case .liveMarkdown: "Simulated input with partial links, code, tables and math"
        case .markdownStreaming: "Recorded Markdown paced by visible characters"
        }
    }

    var note: String {
        switch self {
        case .codeHighlighting:
            "Compare ten Tree-sitter grammars. Switch between Light and Dark Mode to see the highlight.js palette adapt."
        case .longDocument:
            "Scroll between field notes and watch the memory reading. Swipe a table sideways, copy a Swift sample, or drag a selection across paragraphs."
        case .math:
            "Native formula drawing with selection and copy. Tap Replay to watch partially received formulas grow."
        case .string:
            "A lightweight entry point that still uses the same layout and drawing engine."
        case .attributedImageMix:
            "Inline images participate in line breaking, baseline alignment, selection, and copy semantics."
        case .nodeTree:
            "Application data is represented by stable node IDs and rendered without going through Markdown."
        case .table:
            "The table is a built-in rich-text node. Swipe horizontally to inspect every column; selecting it copies tab-separated rows."
        case .markdownSelection:
            "Text selection is enabled. Long-press, adjust the handles if needed, then use the anchored Copy menu."
        case .liveMarkdown:
            "Simulated packets. Text plays at 50 visible units per second. Hidden URLs take no extra time."
        case .markdownStreaming:
            "Recorded input. Link labels appear character by character. Each image or formula takes one step."
        }
    }

    var supportsSelection: Bool {
        self != .string
    }

    @MainActor
    func apply(
        to richTextView: RichTextView,
        constrainedWidth: CGFloat,
        resolver: any RichContentPresentationResolving
    ) {
        switch self {
        case .longDocument:
            // The detail controller schedules this case outside the main actor.
            return
        case .math:
            let parsed = RichMarkdownParser(imageSize: CGSize(width: 24, height: 24)).parse(Self.mathMarkdown, documentID: "math-example")
            apply(document: parsed.document, to: richTextView, constrainedWidth: constrainedWidth, resolver: resolver)
        case .string:
            applyString(to: richTextView)
        case .attributedImageMix:
            applyAttributedImageMix(to: richTextView)
        case .nodeTree:
            apply(
                document: Self.nodeTreeDocument,
                to: richTextView,
                constrainedWidth: constrainedWidth,
                resolver: resolver
            )
        case .table:
            let parsed = RichMarkdownParser(imageSize: CGSize(width: 24, height: 24)).parse(
                Self.tableMarkdown,
                documentID: "table-example"
            )
            apply(
                document: parsed.document,
                to: richTextView,
                constrainedWidth: constrainedWidth,
                resolver: resolver
            )
        case .codeHighlighting:
            let parsed = RichMarkdownParser().parse(Self.codeSamples, documentID: "highlighting")
            apply(document: parsed.document, to: richTextView, constrainedWidth: constrainedWidth, resolver: CodeSampleResolver())
        case .markdownSelection:
            let parsed = RichMarkdownParser(imageSize: CGSize(width: 64, height: 28)).parse(
                Self.markdown,
                documentID: "markdown-example"
            )
            apply(
                document: parsed.document,
                to: richTextView,
                constrainedWidth: constrainedWidth,
                resolver: resolver
            )
        case .markdownStreaming, .liveMarkdown:
            richTextView.setContent(
                RichContentDocument(id: "streaming-example", children: []),
                configuration: Self.renderingConfiguration,
                resolver: resolver
            )
        }
    }

    @MainActor
    private func applyString(to richTextView: RichTextView) {
        let text = "RichTextView renders multiline String values directly. Tap this documentation range to exercise action hit-testing."
        richTextView.text = text
        if let range = text.range(of: "documentation range") {
            richTextView.setTextAction("link:https://github.com/FeliksLv01/RichTextView", range: NSRange(range, in: text))
        }
    }

    @MainActor
    private func applyAttributedImageMix(to richTextView: RichTextView) {
        let font = UIFont.preferredFont(forTextStyle: .body)
        let content = NSMutableAttributedString(
            string: "Text before the image  ",
            attributes: [.font: font, .foregroundColor: UIColor.label]
        )
        content.append(Self.inlineImage(
            id: "attributed-photo",
            systemName: "photo.fill",
            color: .systemBlue,
            font: font,
            label: "Photo"
        ).attributedString)
        content.append(NSAttributedString(
            string: "  continues on the same line. A second icon ",
            attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]
        ))
        content.append(Self.inlineImage(
            id: "attributed-star",
            systemName: "star.fill",
            color: .systemOrange,
            font: font,
            label: "Favorite"
        ).attributedString)
        content.append(NSAttributedString(
            string: " also participates in wrapping and selection.",
            attributes: [.font: font, .foregroundColor: UIColor.label]
        ))
        richTextView.attributedText = content
    }

    @MainActor
    func apply(
        document: RichContentDocument,
        to richTextView: RichTextView,
        constrainedWidth: CGFloat,
        resolver: any RichContentPresentationResolving
    ) {
        richTextView.setContent(
            document,
            configuration: Self.renderingConfiguration,
            resolver: resolver
        )
    }

    @MainActor
    private static func inlineImage(
        id: String,
        systemName: String,
        color: UIColor,
        font: UIFont,
        label: String
    ) -> RichAttributedInlineImage {
        RichAttributedInlineImage(
            id: id,
            source: RichImageSource(
                identifier: systemName,
                image: UIImage(systemName: systemName)?.withTintColor(color, renderingMode: .alwaysOriginal)
            ),
            size: CGSize(width: 24, height: 22),
            font: font,
            copyText: "[\(label)]",
            accessibilityLabel: label
        )
    }

    static let mathMarkdown = #"""
    ## Inline math
    Energy \(E = mc^2\) and the identity \(e^{i\pi}+1=0\) share the text baseline.

    ## Fractions & roots
    $$
    x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}
    $$

    ## Piecewise functions
    $$
    f(n) = \begin{cases} 0, & \text{odd} \\ n, & \text{even} \end{cases}
    $$

    ## Matrices
    $$
    A = \begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}
    $$

    ## Boxed answers
    $$
    \boxed{\text{答案：} \sum_{k=1}^{n} k = \frac{n(n+1)}{2}}
    $$
    """#

    private static let nodeTreeDocument = RichContentDocument(
        root: RichContentNode(
            id: "article",
            type: .root,
            children: [
                RichContentNode(
                    id: "heading",
                    type: .heading,
                    content: RichHeadingContent(level: 2),
                    children: [
                        RichContentNode(
                            id: "heading-text",
                            type: .text,
                            content: RichTextContent(
                                text: "A document assembled from typed nodes",
                                style: RichTextStyle(bold: true, fontScale: 1.35)
                            )
                        )
                    ]
                ),
                RichContentNode(
                    id: "mixed-paragraph",
                    type: .paragraph,
                    children: [
                        RichContentNode(id: "intro", type: .text, content: RichTextContent(text: "Hello ")),
                        RichContentNode(
                            id: "mention",
                            type: .mention,
                            content: RichMentionContent(id: "reader", name: "reader", mentionType: "user")
                        ),
                        RichContentNode(id: "link-prefix", type: .text, content: RichTextContent(text: ", open ")),
                        RichContentNode(
                            id: "link",
                            type: .link,
                            content: RichLinkContent(href: "https://github.com", title: "GitHub", icon: ""),
                            children: [
                                RichContentNode(id: "link-text", type: .text, content: RichTextContent(text: "GitHub"))
                            ]
                        ),
                        RichContentNode(id: "image-prefix", type: .text, content: RichTextContent(text: ", then inspect ")),
                        RichContentNode(
                            id: "inline-image",
                            type: .image,
                            content: RichImageContent(
                                source: Self.remoteImageURL,
                                title: "Remote GitHub image",
                                size: CGSize(width: 64, height: 28)
                            )
                        ),
                        RichContentNode(id: "emoji-prefix", type: .text, content: RichTextContent(text: " and reusable nodes ")),
                        RichContentNode(id: "emoji", type: .emoji, content: RichEmojiContent(code: ":sparkles:", name: "✨"))
                    ]
                ),
                RichContentNode(
                    id: "quote",
                    type: .blockQuote,
                    children: [
                        RichContentNode(
                            id: "quote-text",
                            type: .text,
                            content: RichTextContent(
                                text: "The renderer consumes one stable tree regardless of the source format.",
                                style: RichTextStyle(italic: true)
                            )
                        )
                    ]
                ),
                RichContentNode(
                    id: "semantic-colors",
                    type: .paragraph,
                    children: [
                        RichContentNode(
                            id: "foreground-label",
                            type: .text,
                            content: RichTextContent(
                                text: "Custom foreground",
                                style: RichTextStyle(bold: true, foregroundColor: "systemOrange")
                            )
                        ),
                        RichContentNode(id: "color-separator", type: .text, content: RichTextContent(text: " and ")),
                        RichContentNode(
                            id: "background-label",
                            type: .text,
                            content: RichTextContent(
                                text: "semantic background",
                                style: RichTextStyle(backgroundColor: "secondarySystemFill")
                            )
                        )
                    ]
                ),
                RichContentNode(
                    id: "swift-code",
                    type: .codeBlock,
                    content: RichCodeBlockContent(language: "swift"),
                    children: [
                        RichContentNode(
                            id: "swift-code-text",
                            type: .text,
                            content: RichTextContent(text: "let greeting = \"Hello, RichTextView\"\nprint(greeting) // highlighted\nlet renderer = RichContentRenderer().render(document: document, constrainedWidth: 320, configuration: .standard)")
                        )
                    ]
                ),
                RichContentNode(
                    id: "list-one",
                    type: .numberedList,
                    content: RichListContent(level: 1, index: 1),
                    children: [
                        RichContentNode(id: "list-one-text", type: .text, content: RichTextContent(text: "Reconcile stable IDs"))
                    ]
                ),
                RichContentNode(
                    id: "list-two",
                    type: .numberedList,
                    content: RichListContent(level: 1, index: 2),
                    children: [
                        RichContentNode(id: "list-two-text", type: .text, content: RichTextContent(text: "Reuse layout and render objects"))
                    ]
                )
            ]
        )
    )

    static func prepareLongDocument(
        width: CGFloat, traits: UITraitCollection,
        publish: @MainActor (RichTextLayout, Bool) -> Void
    ) async {
        let author = RichContentNode(id: "field-team", type: .mention,
            content: RichMentionContent(id: "coastal-team", name: "Coastal team", mentionType: "user"))
        let byline = RichContentNode(id: "field-byline", type: .paragraph, children: [author])
        var stream = RichMarkdownStream(documentID: "field-notes", imageSize: CGSize(width: 24, height: 24), previews: [])
        let renderer = RichContentRenderer()
        let session = RichTextLayoutEngine.IncrementalSession()
        var elements: [RichElement] = []
        // Publish the first screen immediately, then finish the remaining document in one pass.
        var first = 1
        for last in [2, 48] {
            guard !Task.isCancelled else { return }
            let chunk = (first == 1 ? "" : "\n\n") + fieldNotes(first...last)
            let update = stream.append(chunk, isFinal: last == 48)
            first = last + 1
            var layout: RichTextLayout?
            traits.performAsCurrent {
                guard !Task.isCancelled else { return }
                // The standard renderer produces one element per visible root child in this example.
                let keep = elements.isEmpty ? 0 : 1 + update.replaceFrom
                let nodes = [byline] + update.document.root.children
                let suffix = RichContentDocument(id: "field-notes", children: Array(nodes.dropFirst(keep)))
                let root = renderer.render(document: suffix, constrainedWidth: width,
                    configuration: renderingConfiguration).snapshot.root
                elements.replaceSubrange(keep..., with: root.children)
                let snapshot = RichElementSnapshot(root: RichContainerElement(id: root.id,
                    children: elements, spacing: root.spacing))
                guard !Task.isCancelled else { return }
                layout = session.layout(snapshot: snapshot,
                    constrainedTo: CGSize(width: width, height: .greatestFiniteMagnitude))
            }
            guard let layout, !Task.isCancelled else { return }
            await publish(layout, last == 48)
        }
    }

    private static func fieldNotes(_ stations: ClosedRange<Int>) -> String {
        var sections: [String] = []
        let instruments = ["Pressure", "Wind speed", "Air temperature", "Humidity", "Rainfall", "Visibility",
                           "Soil temperature", "Solar radiation", "Wind direction", "Dew point", "Cloud cover", "Battery voltage"]
        func row(_ values: [String]) -> String { "| " + values.joined(separator: " | ") + " |" }
        for station in stations {
            sections.append("""
            ## Field station \(station)

            The morning survey records conditions along the coastal transect. Read the [station protocol](https://www.weather.gov/) before comparing the inland sensors with the instruments on the pier.

            > The shore team records a second reading after the tide turns. A change in wind direction can explain a sudden difference between neighboring stations.

            - Check the calibration date and record the reference reading.
            - Compare the last three observations and flag missing samples.
            - Send the completed log to the next watch.

            ```swift
            let station = \(station)
            let readings = [12.4, 12.8, 13.1]
            let mean = readings.reduce(0, +) / Double(readings.count)
            print(station, mean)
            ```
            """)
            if station.isMultiple(of: 8) {
                var table = [row(instruments), row(instruments.map { _ in "---" })]
                for sample in 1...36 {
                    table.append(row(instruments.indices.map { column in
                        column == 0 ? "[Sample \(sample)](https://www.weather.gov/)" : "\(station * sample + column)"
                    }))
                }
                sections.append(table.joined(separator: "\n"))
            }
        }
        return sections.joined(separator: "\n\n")
    }

    private static let markdown = """
    # Markdown document

    Long-press anywhere in this document to select and copy text. The parser supports **bold**, *italic*, `inline code`, [links](https://github.com), and ~~double-tilde strikethrough~~.

    Text before ![Remote GitHub image](https://github.githubassets.com/images/modules/logos_page/GitHub-Logo.png) continues after the network image, demonstrating image and text mixing in Markdown.

    > Block quotes use the same container-node layout as application-built documents.

    1. Ordered list item
    2. A second item with **nested styling**

    - Unordered item
    - Another item with `code`

    | Component | Responsibility | Streaming behavior |
    | :-- | :-- | --: |
    | Node tree | Stable semantic content | Reconciled by node ID |
    | Table | Nested rich cell content | Rows update without replacing the outer attachment |
    | Code block | Tree-sitter highlighting | Incremental syntax tree reuse |

    ```swift
    let view = RichTextView()
    view.isTextSelectionEnabled = true
    let renderer = RichContentRenderer().render(document: document, constrainedWidth: 320, configuration: .standard)
    ```
    """

    private static let codeSamples = """
    ```swift
    // A greeting
    let name = "World"
    print(name)
    ```

    ```python
    def double(n):
        return n * 2
    ```

    ```JSON
    {"ready": true, "count": 42}
    ```

    ```TypeScript
    interface User { name: string }
    ```

    ```JavaScript
    const now = new Date()
    console.log(now)
    ```

    ```kotlin
    fun hello() = "Hello"
    ```

    ```java
    public class Score { int x = 42; }
    ```

    ```go
    package main
    func main() { println(42) }
    ```

    ```bash
    echo "$HOME"
    ```

    ```SQL
    SELECT name FROM users
    WHERE id = 42;
    ```
    """

    private static let tableMarkdown = """
    # Rich table

    Table cells use the same rendering pipeline as the surrounding document.

    | Component | Rendering | Streaming behavior | Status |
    | :-- | :-- | :-- | --: |
    | **Node tree** | Stable semantic content with `inline code` | Reconciles by node ID | Ready |
    | [Links](https://github.com/FeliksLv01/RichTextView) | Remain tappable inside rich cells | Reuses unchanged cell layouts | Ready |
    | Long content | Columns grow up to the configured maximum width and rows expand vertically when content wraps | The outer attachment keeps its identity while rows change | 100% |
    | Selection | The table is one selectable attachment | Copy produces tab-separated rows | Enabled |

    Swipe the table horizontally to reveal the Status column.
    """

    private static let remoteImageURL = "https://github.githubassets.com/images/modules/logos_page/GitHub-Logo.png"

    static var renderingConfiguration: RichContentRenderingConfiguration {
        let font = UIFont.preferredFont(forTextStyle: .body)
        return RichContentRenderingConfiguration(
            font: font,
            lineHeight: font.lineHeight,
            textColor: .label,
            secondaryTextColor: .secondaryLabel,
            linkColor: .link,
            currentMentionTextColor: .label,
            currentMentionBackgroundColor: .tertiarySystemFill,
            contrastBackgroundColor: .secondarySystemBackground,
            blockQuoteColor: .separator,
            codeBackgroundColor: .tertiarySystemFill,
            codeBlockTextColor: .label,
            codeBlockBackgroundColor: .systemBackground,
            codeBlockInsets: RichContainerInsets(top: 12, left: 16, bottom: 12, right: 16),
            codeBlockCornerRadius: 8,
            highlightTextColor: .label,
            highlightBackgroundColor: UIColor.systemYellow.withAlphaComponent(0.35),
            highlightTokens: ["select", "stable IDs"]
        )
    }
}

final class ExampleContentResolver: RichContentPresentationResolving {
    let inputs = false
    func imageSource(
        for node: RichContentNode,
        content: RichImageContent
    ) -> RichImageSource? {
        let placeholder = UIImage(systemName: "photo.fill")?.withTintColor(.systemBlue, renderingMode: .alwaysOriginal)
        return RichImageSource(
            identifier: content.source,
            image: placeholder,
            loadsRemotely: content.source.hasPrefix("https://")
        )
    }

}

private final class CodeSampleResolver: RichContentPresentationResolving {
    let inputs = RichCodeHighlightThemePreset.highlightJS

    func codeBlockPresentation(
        for node: RichContentNode,
        content: RichCodeBlockContent,
        code: String,
        context: RichContentRenderContext
    ) -> RichCodeBlockPresentation? {
        RichCodeBlockHighlighting.presentation(for: code, language: content.language, nodeID: node.id, theme: .highlightJS)
    }
}
