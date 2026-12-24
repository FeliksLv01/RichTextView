# RichTextView

RichTextView uses CoreText for rich text, Markdown, code blocks, tables, images, and custom node trees. It supports UIKit on iOS 15+ and AppKit on macOS 14+. LaTeX typesetting through iosMath is available on iOS.

<table>
  <tr>
    <td align="center"><img src="Documentation/Images/example-node-tree.png" width="240" alt="Unified node tree"><br><sub>Unified node tree</sub></td>
    <td align="center"><img src="Documentation/Images/example-markdown.png" width="240" alt="Markdown selection and Copy menu"><br><sub>Markdown selection and Copy menu</sub></td>
    <td align="center"><img src="Documentation/Images/example-math.png" width="240" alt="Native LaTeX formulas"><br><sub>Native LaTeX formulas</sub></td>
  </tr>
</table>

## Installation

Use Swift Package Manager with a Swift 6.2+ toolchain. For the published iOS release, add the following dependency.

```swift
.package(url: "https://github.com/FeliksLv01/RichTextView.git", .upToNextMinor(from: "0.4.2"))
```

**Upgrading from 0.4.1?** Version 0.4.2 removes global registration and the flat configuration API. [See the migration guide](#migrating-from-041) before updating.

Link only the products you need:

| Product | What it adds |
| --- | --- |
| `RichTextView` | UIKit or AppKit view, CoreText layout engine, tables, selection, and custom nodes |
| `RichTextViewMarkdown` | Markdown parsing, `setMarkdown(_:)`, and streaming sessions (via [MarkdownSyntax](https://github.com/FeliksLv01/MarkdownSyntax)) |
| `RichTextViewHighlighting` | Highlights fenced code with [SyntaxHighlightKit](https://github.com/FeliksLv01/SyntaxHighlightKit) |
| `RichTextViewMath` | Optional iosMath LaTeX typesetting on iOS |

## macOS

For AppKit support, use a checkout of this branch as a local Swift package. The published 0.4.2 tag predates this port.

```swift
import AppKit
import RichTextView
import RichTextViewMarkdown

@MainActor
func makeMessageView() -> RichTextView {
    let view = RichTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 100))
    view.isTextSelectionEnabled = true
    view.configuration.codeBlock.overflowBehavior = .horizontalScroll
    view.setMarkdown("**Hello** from AppKit")
    return view
}
```

For a reusable table row, create a `RichElementSnapshot(attributedText:)` and measure it using `RichTextLayoutEngine.layout(snapshot:constrainedTo:)` off the main thread. On the main actor, set the view frame and call `apply(layout)`. A precomputed layout stays fixed until you supply a replacement. Recompute it when the column width changes. Use `setImage(_:for:)` for fixed-size inline images and `prepareForReuse()` to cancel pending loads and remove mounted attachments.

The AppKit view supports selection, copy, action callbacks, and horizontally scrolling tables and code. Hosts decide which links to open. The macOS highlighting adapter supports GitHub, GitHub Dark, Xcode, Monokai and Dracula. Other themes fall back to plain code. Run `swift test` on macOS to exercise the AppKit view and shared Markdown pipeline.

## Quick Start

### 1. Display Markdown

```swift
import RichTextView
import RichTextViewMarkdown

let richTextView = RichTextView()
richTextView.setMarkdown("""
# Hello RichTextView

Supports **bold**, `inline code`, [links](https://github.com/FeliksLv01/RichTextView), tables, and \\(E = mc^2\\).
""")
```

`RichTextView` lays out automatically for its width and re-renders when its bounds change.

### 2. Configure a view

RichTextView 0.4.2 uses a value-type configuration. Set only the properties you need. The highlighting and math imports are optional.

```swift
import RichTextView
import RichTextViewMarkdown
import RichTextViewHighlighting
import RichTextViewMath

var config = RichTextView.Configuration()
config.codeBlock.theme = .github
config.codeBlock.font = .monospacedSystemFont(ofSize: 16, weight: .medium)
config.math = .iosMath

let view = RichTextView(configuration: config)
view.setMarkdown("```swift\nlet answer = 42\n```")
```

Each view gets its own copy. Use `view.configuration` to refresh a displayed document in place.

```swift
view.configuration.codeBlock.theme = .init(name: "github-dark")
view.configuration.inlineCode.font = .systemFont(ofSize: 15)
```

A configuration passed to `setContent` or `setMarkdown` overrides the view style for that document. Streams capture the view style at creation unless you supply `RichMarkdownStreamOptions(configuration:)`.

### 3. Stream Markdown (AI Chat / Typewriter)

Retain a `RichMarkdownStreamSession` per message and feed only newly arrived chunks. It handles incremental parsing, partial syntax previews (unfinished links, images, emphasis, code fences, tables, and formulas), background layout, and smooth updates automatically:

```swift
import RichTextView
import RichTextViewMarkdown

// Set `paced: true` for a steady 50 chars/sec typewriter effect regardless of network chunk size,
// or `paced: false` to render each chunk immediately as it arrives.
let session = richTextView.makeMarkdownStream(paced: true) { update in
    // Optional: resize scroll view or auto-scroll to bottom
    // update.layout.contentSize.height
}

session.append("# Streaming answer\n\n")
session.append("Open [RichTextView](https://github.com/FeliksLv01/RichTextView).")
session.finish()
```

If the container width changes (for example on rotation) or the view starts with a zero frame, call `session.updateLayout()` in `viewDidLayoutSubviews()`. Call `session.cancel()` when discarding the message.

### 4. Plain Text, Attributed Text, or Structured Node Trees

Markdown is just one input adapter. You can also feed `String`, `NSAttributedString`, or a typed `RichContentDocument` directly:

```swift
let view = RichTextView()

// Simple text
view.text = "Hello world"

// Or a structured node tree (text, mentions, links, images, quotes, lists, custom nodes)
view.setContent(RichContentDocument(
    id: "article",
    children: [
        .paragraph(id: "paragraph-1", text: "A unified rich-text tree")
    ]
))
```

---

## Common Recipes

### Text Selection & Copy Menu

```swift
richTextView.isTextSelectionEnabled = true
```

Long-press selects content across text, code blocks, tables (copies tab-separated rows), and LaTeX formulas (copies LaTeX source). See `ExampleSelectionMenuPresenter` in [Example](Example) for an anchored Copy menu implementation.

### Remote Images

`RichTextView` intentionally does not bundle networking or image caching. Provide a `RichImageLoader` to `RichTextView(imageLoader:)` — see `ExampleRemoteImageLoader` in [Example](Example) for a cancellable `URLSession` implementation.

### Code Blocks & Tables

- **Code blocks** wrap and collapse after 15 lines by default, with a language header and built-in Copy action. Use `view.configuration.codeBlock.overflowBehavior = .horizontalScroll` for horizontal scrolling.
- **Highlighting** uses the 14 pt system monospaced font by default. Set `view.configuration.codeBlock.font` for both highlighted and plain code. Inline code uses `view.configuration.inlineCode.font`.
- **Themes** include `.github`, `.xcode`, `.monokai` and `.dracula`. On iOS, select any of the 249 bundled palettes by name with `view.configuration.codeBlock.theme = .init(name: "github-dark")`. Missing language labels, unknown languages and unavailable themes fall back to plain text. Streaming reuses matching source prefixes and finishes with a full snapshot.
- **Tables** render as horizontally scrollable attachments whose cells support inline formatting, links, and selection. Customize via `view.configuration.tableStyle`.

### LaTeX Formulas

With `view.configuration.math = .iosMath`, inline `\(…\)` and display `$$…$$` / `\[…\]` formulas render natively in CoreText (no `UILabel` per formula). During streaming, incomplete invalid formulas stay hidden until valid; final invalid input falls back to readable LaTeX source.

---

## Advanced Usage & Architecture

Under the hood, `RichTextView` uses a four-stage immutable pipeline:

```text
Markdown / Host Data  →  RichContentDocument  →  RichElementSnapshot  →  RichTextLayout  →  RichTextView
```

For full control — such as background pre-layout in `UITableView`/`UICollectionView`, custom `RichContentNodeType` builders, or custom streaming orchestration — you can use the lower-level building blocks directly:

- `RichMarkdownParser` / `RichMarkdownStream` (with configurable `RichMarkdownPreviews`)
- `RichContentTypewriter` (visible-unit pacing independent of Markdown syntax)
- `RichContentRenderer` (element caching and custom `RichContentElementBuilderRegistry`)
- `RichTextLayoutEngine` & `RichTextLayoutEngine.IncrementalSession` (reusable block-level layout)

```swift
// Example: custom UIView node in one registration call
extension RichContentNodeType {
    static let answerCard = Self(rawValue: "answer-card")
}
struct AnswerCardContent: RichContentNodeContent {
    let title: String
}

let registry = RichContentElementBuilderRegistry.standard.registeringView(
    .answerCard,
    content: AnswerCardContent.self,
    size: { _, context in CGSize(width: context.constrainedWidth, height: 80) },
    makeView: { AnswerCardView() },
    updateView: { view, content in view.configure(title: content.title) }
)

richTextView.setContent(document, registry: registry)
```

Read [Documentation/Architecture.md](Documentation/Architecture.md) for full details on threading, caching, custom builders (`inputs: Hashable`), attachments, interaction, and viewport tiling.

---

## Project Structure & Example App

```text
Sources
├── Core          Unified node-tree model, reveal projector, and typewriter clock
├── Rendering     Node builders, CoreText layout engine, views, and selection
├── Markdown      Optional MarkdownSyntax adapter, streaming previews, and session API
├── Highlighting  SyntaxHighlightKit adapter
└── Math          Optional iosMath typesetting
```

The [Example](Example) app demonstrates every integration style (`String`, attributed text, node tree, scrollable table, selectable Markdown, LaTeX replay, live streaming, and long-document scrolling). Generate and build it with:

```bash
./Scripts/test-example.sh
```

`Example/RichTextViewExample.xcodeproj` is generated by XcodeGen from `Example/project.yml` and is intentionally not committed.

---

## Migrating from 0.4.1

Create a `RichTextView.Configuration` and pass it to `RichTextView(configuration:)`. Remove the app delegate calls that registered the highlighter and math renderer. Set `config.codeBlock.theme` and `config.math` on the configuration instead. Move code style settings under `config.codeBlock` and `config.inlineCode`. For a stream-specific override, use `RichMarkdownStreamOptions(configuration:)`.

To customize code rendering, supply a `RichContentPresentationResolving` instance to the view or stream. Its code block presentation takes precedence over the theme.

## Migrating from 0.2.0

- **SwiftPM only**: CocoaPods support ended in 0.3.0. Switch to SwiftPM and link the products you need (`RichTextView`, `RichTextViewMarkdown`, `RichTextViewHighlighting`, `RichTextViewMath`).
- **Closed `RichElement`**: `RichElement` is no longer open for external subclassing; use custom node builders returning supported elements or an attachment provider.
- **Markdown converters**: Custom converters now declare `RichMarkdownNode.Kind` and receive `RichMarkdownNode` (backed by `MarkdownSyntax 0.2.0`, which requires double tildes `~~` for strikethrough).

## License

Starting with 0.4.1, RichTextView’s original code is available under the [MIT License](LICENSE). Dependencies and bundled resources retain their own licenses. See [third-party notices](THIRD_PARTY_NOTICES.md).
