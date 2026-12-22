# RichTextView

A UIKit rich-text renderer built on CoreText for Markdown, AI streaming responses, code blocks, tables, LaTeX formulas, images, and custom node trees — with native text selection and smooth scrolling on iOS 15+.

<table>
  <tr>
    <td align="center"><img src="Documentation/Images/example-node-tree.png" width="240" alt="Unified node tree"><br><sub>Unified node tree</sub></td>
    <td align="center"><img src="Documentation/Images/example-markdown.png" width="240" alt="Markdown selection and Copy menu"><br><sub>Markdown selection and Copy menu</sub></td>
    <td align="center"><img src="Documentation/Images/example-math.png" width="240" alt="Native LaTeX formulas"><br><sub>Native LaTeX formulas</sub></td>
  </tr>
</table>

## Installation

Add `RichTextView` via Swift Package Manager (iOS 15+, Swift 6.2+ toolchain):

```swift
.package(url: "https://github.com/FeliksLv01/RichTextView.git", .upToNextMinor(from: "0.4.1"))
```

Link only the products you need:

| Product | What it adds |
| --- | --- |
| `RichTextView` | Core UIKit view, CoreText layout engine, tables, selection, and custom nodes |
| `RichTextViewMarkdown` | Markdown parsing, `setMarkdown(_:)`, and streaming sessions (via [MarkdownSyntax](https://github.com/FeliksLv01/MarkdownSyntax)) |
| `RichTextViewHighlighting` | Highlights fenced code with [SyntaxHighlightKit](https://github.com/FeliksLv01/SyntaxHighlightKit) |
| `RichTextViewMath` | Optional iosMath LaTeX typesetting |

If you link `RichTextViewHighlighting` or `RichTextViewMath`, register them once at app launch (otherwise code blocks render as plain text and formulas show their LaTeX source):

```swift
import RichTextView
import RichTextViewHighlighting
import RichTextViewMath

// In application(_:didFinishLaunchingWithOptions:)
RichCodeBlockHighlighting.useBuiltIn(theme: .github) // .github, .xcode, .monokai, .dracula
RichLatexElementBuilder.useBuiltIn()
```

---

### Code highlighting in 0.4.x

The optional highlighting product now uses [SyntaxHighlightKit](https://github.com/FeliksLv01/SyntaxHighlightKit) for native Swift rendering. Existing registration calls, presets and theme names from 0.3.1 continue to work. No JavaScript runtime is needed for highlighting.

The example uses the GitHub theme. Pick a preset or use one of the 249 palette names. To follow an appearance change, register the new theme and render again.

```swift
RichCodeBlockHighlighting.useBuiltIn(theme: .init(name: "github-dark"))
```

Use a language identifier or alias on code fences. Missing labels, unknown languages and unavailable themes fall back to plain text. During Markdown streaming, the plugin reuses an unchanged prefix for supported languages. It starts a new session after edits or language changes and uses a full render for the final snapshot. The renderer controls padding and corner radius through `RichContentRenderingConfiguration`.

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

### 2. Stream Markdown (AI Chat / Typewriter)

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

### 3. Plain Text, Attributed Text, or Structured Node Trees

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

- **Code blocks** wrap and collapse after 15 lines by default, with a language header and built-in Copy action. Set `configuration.codeBlockOverflowBehavior = .horizontalScroll` to scroll horizontally instead.
- **Tables** render as horizontally scrollable attachments whose cells support inline formatting, links, and selection. Customize via `RichContentRenderingConfiguration.tableStyle`.

### LaTeX Formulas

With `RichTextViewMath` registered, inline `\(…\)` and display `$$…$$` / `\[…\]` formulas render natively in CoreText (no `UILabel` per formula). During streaming, incomplete invalid formulas stay hidden until valid; final invalid input falls back to readable LaTeX source.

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

## Migrating from 0.2.0

- **SwiftPM only**: CocoaPods support ended in 0.3.0. Switch to SwiftPM and link the products you need (`RichTextView`, `RichTextViewMarkdown`, `RichTextViewHighlighting`, `RichTextViewMath`).
- **Explicit plugin registration**: Call `RichCodeBlockHighlighting.useBuiltIn(theme:)` and `RichLatexElementBuilder.useBuiltIn()` at app launch if you use highlighting or LaTeX.
- **Closed `RichElement`**: `RichElement` is no longer open for external subclassing; use custom node builders returning supported elements or an attachment provider.
- **Markdown converters**: Custom converters now declare `RichMarkdownNode.Kind` and receive `RichMarkdownNode` (backed by `MarkdownSyntax 0.2.0`, which requires double tildes `~~` for strikethrough).

## License

Starting with 0.4.1, RichTextView’s original code is available under the [MIT License](LICENSE). Dependencies and bundled resources retain their own licenses. See [third-party notices](THIRD_PARTY_NOTICES.md).
