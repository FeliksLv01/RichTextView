# RichTextView Architecture

RichTextView is a unified rich-text node-tree renderer for UIKit, backed by
CoreText. Its primary semantic contract is `RichContentDocument`: Markdown and
custom structured inputs can be normalized into that tree before rendering.
Markdown is one built-in input adapter, not the renderer's data model.
`RichTextView` also has convenience `String` and `NSAttributedString` paths.

## Products and source layout

The core `RichTextView` product has no third-party dependencies.
`RichTextViewMarkdown`, `RichTextViewHighlighting` and `RichTextViewMath` depend on
the core and add MarkdownSyntax, SyntaxHighlightKit and iosMath respectively.
The view supplies its configuration to document, Markdown and streaming inputs.
A per-call configuration overrides that default. A stream captures the selected
style when the session starts. The optional modules supply named themes and
the iosMath renderer without requiring application startup hooks.

Each code block builder creates a highlighter on demand for the selected theme
and font. Changing either replaces the highlighter. Highlighters share compiled
grammars and keep separate bounded caches keyed by source bytes and canonical
language. Each open node retains only its latest snapshot
and a streaming session. For matching languages, the adapter compares UTF-8
bytes and passes just the suffix to the session. Replacements and language
changes start a new session. The engine rescans the entire block for languages
without prefix reuse. A final render uses the completed-block cache or a full
scan, then releases the session. Eviction and memory warnings also release
stream state. The renderer supplies block padding and corner radius.
See [view configuration](../README.md#2-configure-a-view) for usage.

Source code is grouped by responsibility:

```text
Sources
├── Core
│   ├── Model       Immutable unified node-tree values
│   └── Transform   Reconciliation and projection
├── Rendering
│   ├── Adapter     Semantic document to render-element bridge
│   ├── Builder     Element builders
│   ├── Element     Render input model
│   ├── Layout      CoreText layout and run boxes
│   ├── Render      Retained render tree and drawing layer
│   └── View        UIKit host, interaction, and selection
├── Highlighting    Code block highlighter and bundled theme names
├── Math            iosMath implementation of RichFormulaLayout
└── Markdown
    ├── Adapter     Parser and converter registry
    └── Converter   MarkdownSyntax AST converters
```

## Data flow

```text
Application models ── custom adapter ──┐
Markdown ── RichMarkdownParser ────────┼── RichContentDocument
Other formats ── custom parser ───────┘
    ↓ RichContentRenderer
RichElementSnapshot
    ↓ RichTextLayoutEngine
RichTextLayout
    ↓ RichTextView
CALayer drawing + hosted attachment views
```

The renderer only consumes the unified node tree. Applications may construct it
directly or add adapters for any source format. Node types are open-ended:
applications define `RichContentNodeType(rawValue:)` values and register a
`RichContentElementBuilding` implementation with
`RichContentElementBuilderRegistry`. Built-in builders can also be replaced by
node type when a product needs different presentation. Builders compose the
supported element types. Use `RichAttachmentElement` for custom UIKit content.

## Core model

`RichContentDocument` is the semantic representation. Nodes carry IDs, typed
equatable content and children. Callers should keep an ID stable for the same
logical node across updates. The model has no UIKit dependency and is safe to
prepare away from the main thread.

`RichContentDocumentRevealProjector` creates a visible projection for
progressive rendering without mutating the source document. The projector's
`previousProjection` parameter does not currently affect the result.
`RichContentTypewriter` retains cumulative unit counts for unchanged root
children and projects just the partially visible block.

## Input adapters

An input adapter converts structured source data into `RichContentDocument`.
Application models, server schemas, and document formats can share the renderer
once they produce stable node IDs, typed equatable content and children. Direct
`String` and `NSAttributedString` assignment is a separate convenience path.

### Markdown

`RichMarkdownParser` is the built-in adapter from Markdown into the node tree.
It parses through a registry of small node converters. Callers can register
custom converters and provide an HTML resolver without changing the built-in
pipeline.

Each RichMarkdownParser source parse processes the entire input. The `previousDocument` parameter
is accepted but does not currently drive parsing or reuse. Markdown node IDs
are based on AST paths, so inserting a block before an existing block can
change the latter's ID.

The adapter uses MarkdownSyntax 0.2.x with its standard options. Inline and
display math map to `RichMathContent`. Single tildes stay literal. When
streaming, each code block's `isClosed` flag determines whether to follow
its tail, including inside quotes and lists.

`RichMarkdownNode` exposes the original block or inline value and the list
and table components needed for stable child paths. The registry dispatches
on `RichMarkdownNode.Kind`. Callers can supply a `MarkdownDocument` directly
to control parsing options or reuse a parsed tree.
Typesetting stays in `RichTextViewMath`.
Applications that use only the core renderer do not link Markdown.

## Rendering and layout

`RichContentRenderer` resolves semantic values into rendering elements using an
injected configuration and builder registry. The immutable
`RichElementSnapshot` feeds `RichTextLayoutEngine`, which produces all text,
decoration, image, and attachment geometry before views are created.

Text is measured and drawn with CoreText. Stable element IDs, content equality,
builder inputs, and unchanged child elements allow render objects and cached
text layouts to be reused across updates.

Code and table builders retain presentation inputs. The layout engine resolves
code wrapping, collapse controls, table viewports and cell geometry after
subtracting parent insets. A snapshot can be measured again at another width.
Engine-produced layouts retain the snapshot, so `apply(layout)` installs the
matching source and geometry together. A precomputed layout stays fixed across
width changes. Supply a new layout or use `setContent` for automatic reflow.

Tables are built-in block attachments with a horizontal `UIScrollView`. Each
cell is rendered from its child elements by the same CoreText pipeline; column
widths are clamped, row heights expand to their richest cell, and the table
attachment keeps stable identity across streaming updates. Table colors,
padding, borders, column bounds, and row height are supplied by
`RichTableStyle`.

For streaming input through the lower-level API, callers retain a renderer and
layout engine per document stream. The renderer recursively builds children and
compares content, builder/resolver inputs, child elements, width, traits, and
configuration before reusing an element. Changes to those inputs can invalidate
reuse. Math measurement uses a bounded cache. The view guards asynchronous
layout results with a generation, and the drawing layer rejects obsolete
display work. Small views replace their bitmap atomically.

On macOS, asynchronous drawing follows the enclosing scroll view automatically.
Views larger than 1024 points on either axis use 512-point tiles. Visible tiles
take priority. Prefetch extends half a viewport (up to 256 points per side),
and retained tiles extend one viewport (up to 512 points per side), rounded
outward to tile boundaries. Image delivery invalidates the affected tiles.
Use `updateVisibleRect(_:)` to override clipping, `.null` to release offscreen
pixels, and `nil` to resume automatic clipping. Each view owns its own bitmaps.
Setting `displaysAsynchronously` to false keeps AppKit drawing synchronous.

On iOS, large views use
Core Animation tiles by default. For a scrollable document,
pass the viewport in view coordinates to `updateVisibleRect(_:)` as scrolling
and layout change. The renderer draws 512-point square tiles on a serial
background queue, prioritizes visible tiles, prefetches half a viewport
and keeps up to one extra viewport on each side, rounded to tile boundaries.
Horizontal code blocks track both their own scroll position and the enclosing
scroll view automatically. Pass `.null` for a fully offscreen document to
release its viewport tiles. A temporary zero size leaves the current tiles in
place. Pass `nil` to restore automatic Core Animation tiling.
Message lifecycle, stream-part merging, and typewriter pacing remain
application concerns.

For append-only input, keep one `RichMarkdownStream` per document. It uses
the standard converters and maps MarkdownSyntax block offsets to root child
offsets. Apply updates in order. `replaceFrom` can move backwards when a later
reference definition changes an earlier link. Pass `isFinal: true` with the last
chunk to finish unterminated code blocks. Create a new stream for replay or
edits to previously appended text.

`RichTextLayoutEngine.IncrementalSession` retains the last layout and block
boundaries. It resumes after the longest prefix of identical element instances,
restoring the vertical cursor, maximum width, selection offsets and code text.
Changes to constraints, traits, root ID or spacing invalidate that prefix.
Mixed inline roots, decorated roots and roots with insets use full layout.
Each published layout still builds its drawing and interaction indexes.
Use a session serially and call `reset()` to drop the previous layout.

### Partial Markdown

`RichMarkdownStream` commits complete source lines to MarkdownSyntax. The
stream previews the active line on a copy of the parser. Temporary delimiters
never enter the committed source. MarkdownSyntax can still revisit earlier
blocks for references, lists and tables. The final update consumes the original
tail. Send an empty final chunk if the last data chunk has already arrived.

`RichMarkdownPreviews` enables these behaviors by default.

| Option | While the input is incomplete |
| --- | --- |
| `.links` | Show the label without an action. Wait for a closed destination or a complete reference definition. |
| `.images` | Reserve the configured size using a local image. Skip the resolver and remote loading. |
| `.inlineCode` | Match the opening backtick run and preserve literal syntax inside it. |
| `.emphasis` | Preview strong, italic and double-tilde strikethrough on the active line. |
| `.math` | Preview inline `\(…\)` and display `$$…$$` or `\[…\]` using the installed math renderer. |
| `.tables` | Preview a pipe-prefixed header while its separator arrives, subject to MarkdownSyntax table validation. |
| `.blockMarkers` | Hold pending list and heading markers and avoid copying partial closing fences into code. |
| `.html` | Hold an unfinished inline tag. Completed HTML uses the existing converter. |

Fenced code keeps its detected language and configured highlighting. Unclosed
fences inside lists and quotes also follow their own syntax state. Previews
are best effort for ambiguous syntax. Pass `previews: []` for literal prefix
parsing or choose a subset such as `previews: [.links, .images]`.
A repeated visible snapshot can have `replaceFrom` equal to both the old and
new child counts. Consumers can skip drawing that update. Always render the
final update to resolve streaming-specific styles.

### Typewriter pacing

Call `RichContentTypewriter.receive` with each parsed snapshot in order.
`replaceFrom` must refer to the previous snapshot received by the writer.
Pass zero if updates were dropped. Call `frame(at:)` with a monotonic timestamp
in seconds on each display refresh, even after the final input arrives. Stop
when `isComplete` is true. A nil frame means there is nothing new to display.
Keep rendering in streaming mode until that last visible frame.

Text and link labels consume one unit per Swift Character. Image URLs, link
destinations and Markdown delimiters consume no time. Images and rendered
formulas use one unit each. Code reveals its text and remains in streaming
mode until fully visible. `revealsMathSource` is available for formula replay.
The default rate is 50 units per second. Fractional progress carries between
frames. A slow frame can reveal at most four units by default. When input
runs out the writer waits, without accumulating a burst of overdue text.

The example app demonstrates three input patterns.

- **Streaming Markdown typewriter** parses recorded input once and plays the document by visible units.
- **Live Markdown stream** simulates 12-character packets, topping up the buffer when fewer than eight visible units remain. Real network producers can feed the writer as packets arrive. A sustained shortfall of visible input will still interrupt playback.
- **Long Document** publishes two stations first, then renders the remaining batches in the background with previews disabled.

The two typewriters sample a display link. A serial actor prepares at most
one frame at a time, including parsing, rendering and layout. The main actor
checks the current width and traits before installing the prepared layout.

## Attachments and images

Attachments use `RichAttachmentViewProvider`. The renderer owns their geometry
and lifecycle, while the application creates and configures the UIKit views.

Remote image loading is abstracted by `RichImageLoader`. RichTextView does not
depend on a networking or image-cache library. Loaded pixels invalidate display
without changing the declared image geometry. Cell layouts contribute their
image sources to the host. A shared identifier triggers one request, and each
table receives only the images used by its cells.

## Interaction and selection

`RichTextViewInteractionDelegate` receives element actions and selection
callbacks. Selection uses semantic positions and ranges to map a selection
across CoreText runs and rebase it after layout changes while element IDs and
intra-element offsets remain valid. Long presses and handle drags retain their
anchors in the same semantic coordinates. The highlight scrolls with its text.
Each window hosts the active selection’s two handles in a pass-through overlay
clipped to the vertical scroll viewport. Applications can customize selection menus
through `RichSelectionMenuPresenting`.

## Threading

The layout engine locks cache operations only. Each request has its own
layout state. Concurrent misses may independently typeset the same text.
An unchanged block can reuse its previous run box when element identity,
width, origin and UTF-16 offset still match. The cache holds weak references
to the source block and run box.

`setContent` constructs its snapshot on the main actor, including resolver calls,
code styling and formula preparation. With `laysOutAsynchronously` enabled,
the view coalesces queued layout requests and checks cancellation between
blocks and cells. A CoreText call already in progress runs to completion.
Simple text and `sizeThatFits` use synchronous measurement. For background
snapshot preparation, use a dedicated renderer with thread-safe inputs.

UIKit view creation, view hierarchy mutation, selection UI and final layer
content assignment run
on the main thread. Asynchronous drawing is guarded by a monotonically changing
display token so obsolete work cannot replace newer content.

## Dependency boundaries

The library intentionally does not own application routing, analytics, theme,
networking, image caching, message models, or persistence. Those concerns enter
through semantic documents, rendering configuration, image loaders, attachment
providers, and interaction delegates.
