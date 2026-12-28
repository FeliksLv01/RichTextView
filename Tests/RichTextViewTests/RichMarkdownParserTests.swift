#if canImport(UIKit)
import XCTest
import MarkdownSyntax
import UIKit
import iosMath
@testable import RichTextView
@testable import RichTextViewMarkdown
@testable import RichTextViewMath
@testable import RichTextViewHighlighting

final class RichMarkdownParserTests: XCTestCase {
    func testInlineAndFittedLatexSkipCache() throws {
        let engine = RichTextLayoutEngine()
        for isBlock in [false, true] {
            let math = try XCTUnwrap(RichLatexLayout(latex: "x", pointSize: 16, isBlock: isBlock, color: .black))
            let latex = RichLatexElement(id: "latex", latex: "x", isBlock: isBlock, layout: math)
            let snapshot = RichElementSnapshot(root: RichContainerElement(id: "root", children: [latex]))
            let layout = engine.layout(snapshot: snapshot, constrainedTo: CGSize(width: 200, height: 80))
            XCTAssertEqual(layout.textRunBoxes.count, 1)
            XCTAssertEqual(engine.cachedLayoutCount, 0)
        }
    }

    func testPreparsedMathNodes() {
        let markup = MarkdownDocument(parsing: "\\(x\\)\n\n$$y$$", options: [.math])
        let result = makeParser().parse(markup, documentID: "math-ast")
        let math = flatten(result.document.root).compactMap { $0.content(as: RichMathContent.self) }
        XCTAssertEqual(math.map(\.latex), ["x", "y"])
        XCTAssertEqual(math.map(\.isBlock), [false, true])
    }

    func testStreamingUsesEachSyntaxFenceState() {
        let parser = makeParser()
        let source = "~~~swift\nclosed\n~~~\n\n> ```swift\n> open"
        let markup = MarkdownDocument(parsing: source)
        func states(_ result: RichMarkdownParseResult) -> [Bool] {
            flatten(result.document.root).compactMap { $0.content(as: RichCodeBlockContent.self)?.isStreaming }
        }
        XCTAssertEqual(states(parser.parse(source, documentID: "source", streaming: true)), [false, true])
        XCTAssertEqual(states(parser.parse(markup, documentID: "ast", streaming: true)), [false, true])
        XCTAssertEqual(states(parser.parse(markup, documentID: "final")), [false, false])
    }

    func testOrderedListStartAndNestedIndices() {
        let result = makeParser().parse("3. three\n   1. nested\n4. four", documentID: "list")
        let items = flatten(result.document.root).compactMap { $0.content(as: RichListContent.self) }
        XCTAssertEqual(items.map(\.index), [3, 1, 4])
        XCTAssertEqual(items.map(\.level), [1, 2, 1])
    }

    func testReplacingTextConverterPreservesStyleAndPath() throws {
        struct UppercaseText: RichMarkdownNodeConverting {
            let kind = RichMarkdownNode.Kind.text
            func convert(
                _ markup: RichMarkdownNode,
                children: [RichContentNode],
                context: RichMarkdownConversionContext
            ) -> [RichContentNode] {
                guard case .inline(.text(let value)) = markup else { return [] }
                return RichMarkdownTextConverter().convert(
                    .inline(.text(value.uppercased())), children: children, context: context
                )
            }
        }
        let registry = RichMarkdownNodeConverterRegistry.standard(imageSize: CGSize(width: 20, height: 20))
        let parser = RichMarkdownParser(registry: registry.replacing(UppercaseText()))
        let result = parser.parse("**hello**", documentID: "custom")
        let node = try XCTUnwrap(flatten(result.document.root).first { $0.type == .text })
        XCTAssertEqual(node.id, "custom/0/0/0")
        XCTAssertEqual(node.plainText, "HELLO")
        XCTAssertEqual(node.content(as: RichTextContent.self)?.style.bold, true)
    }

    func testStreamingFenceAndIndentedCodePreserveMathDelimiters() throws {
        for source in ["```swift\n\\(value\\)", "    \\(value\\)", "> ```\n> \\(value\\)\n> ```"] {
            let nodes = flatten(makeParser().parse(source, documentID: "code", streaming: true).document.root)
            let block = try XCTUnwrap(nodes.first { $0.type == .codeBlock })
            XCTAssertTrue(block.plainText.contains(#"\(value\)"#))
        }
    }

    func testLiteralMathMarkerNamesRemainCode() {
        let source = "`richmath:abc`\n\n```blockmath\nprint(1)\n```"
        let nodes = flatten(makeParser().parse(source, documentID: "literal").document.root)
        XCTAssertFalse(nodes.contains { $0.type == .math })
        XCTAssertTrue(nodes.contains { $0.type == .codeBlock })
        XCTAssertTrue(nodes.contains { $0.plainText == "richmath:abc" })
    }

    func testMathDoesNotRewriteCode() throws {
        let source = #"""
        中文 `\(literal\)` and \(x\)

        ```python
        pattern = r"\(abc\)"
        $$
        value
        $$
        ```

        ~~~
        \[literal\]
        ~~~
        """#
        let nodes = flatten(makeParser().parse(source, documentID: "math-code").document.root)
        XCTAssertEqual(nodes.filter { $0.type == .math }.count, 1)
        let blocks = nodes.filter { $0.type == .codeBlock }
        XCTAssertTrue(blocks.first?.plainText.contains(#"\(abc\)"#) == true)
        XCTAssertTrue(blocks.first?.plainText.contains("$$") == true)
        XCTAssertTrue(blocks.last?.plainText.contains(#"\[literal\]"#) == true)
        XCTAssertTrue(nodes.contains { $0.plainText == #"\(literal\)"# })
    }

    func testMarkdownLinkCarriesTypedActionThroughReveal() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/reference"))
        let document = makeParser().parse("[Reference](\(url.absoluteString))", documentID: "doc").document
        let partial = RichContentDocumentRevealProjector().project(document, visibleUnitCount: 3).document
        for root in [document.root, partial.root] {
            XCTAssertEqual(flatten(root).first { $0.type == .link }?.action, RichAction(.link(url)))
        }
    }

    func testStreamingLeavesIncompleteEmphasisAndMathUnstyled() {
        let parser = makeParser()
        let strong = parser.parse("Prefix ** ddddd", documentID: "strong", streaming: true)
        let strongText = flatten(strong.document.root).compactMap { $0.content(as: RichTextContent.self) }
        let math = parser.parse("Value \\(x^2", documentID: "math", streaming: true)

        XCTAssertEqual(strong.plainText, "Prefix ** ddddd")
        XCTAssertFalse(strongText.contains { $0.style.bold })
        XCTAssertFalse(flatten(math.document.root).contains { $0.type == .math })
    }

    func testCompleteParsingKeepsUnclosedMarkupLiteral() {
        let parsed = makeParser().parse("Prefix ** ddddd and \\(x^2", documentID: "literal")

        XCTAssertEqual(parsed.plainText, "Prefix ** ddddd and (x^2")
        XCTAssertFalse(flatten(parsed.document.root).contains { $0.type == .math })
    }

    @MainActor
    func testThirdLevelBulletIsSmallerThanParentBullets() throws {
        let parsed = makeParser().parse(
            "- 111\n  - 222\n    - eeee",
            documentID: "nested-bullets"
        )
        let rendered = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 320,
            configuration: .standard
        )
        let markers = flattenElements(rendered.snapshot.root).compactMap { element -> NSAttributedString? in
            guard
                let container = element as? RichContainerElement,
                case let .listMarker(attributedText, _) = container.decoration
            else { return nil }
            return attributedText
        }
        let fonts = try markers.map { marker in
            try XCTUnwrap(marker.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        }

        XCTAssertEqual(markers.map(\.string), ["•", "◦", "▪"])
        XCTAssertEqual(fonts[0].pointSize, fonts[1].pointSize)
        XCTAssertEqual(fonts[2].pointSize, fonts[1].pointSize * 0.4, accuracy: 0.001)
        XCTAssertEqual(
            markers[2].attribute(.baselineOffset, at: 0, effectiveRange: nil) as? CGFloat,
            (fonts[1].xHeight - fonts[2].capHeight) / 2
        )
    }

    @MainActor
    func testLatexElementsDrawWithoutViewAttachments() throws {
        let renderer = RichContentRenderer()
        func render(_ latex: String, streaming: Bool = true) -> RichElementSnapshot {
            renderer.render(document: makeParser().parse(
                "Inline \\(x^2 + y^2\\).\n\n$$\n" + latex + "\n$$", documentID: "math"
            ).document, constrainedWidth: 320, configuration: .init(math: .iosMath), streaming: streaming).snapshot
        }
        let initial = render("x")
        let formulas = flattenElements(initial.root).compactMap { $0 as? RichLatexElement }
        XCTAssertEqual(formulas.count, 2)
        let block = try XCTUnwrap(formulas.last)
        XCTAssertGreaterThan(block.size.width, 0)
        let layout = RichTextLayoutEngine().layout(snapshot: initial, constrainedTo: CGSize(width: 320, height: 1000))
        XCTAssertTrue(layout.attachmentRunBoxes.isEmpty)
        XCTAssertEqual(layout.textRunBoxes.last?.frame.width, 320)
        XCTAssertEqual(block.copyText, "$$x$$")
        let blockRun = try XCTUnwrap(layout.textRunBoxes.last)
        let height = Int(ceil(blockRun.layout.size.height))
        let context = try XCTUnwrap(CGContext(data: nil, width: 320, height: height, bitsPerComponent: 8,
            bytesPerRow: 320 * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        blockRun.layout.draw(in: context, canvasHeight: CGFloat(height), origin: .zero, isCancelled: { false })
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let occupiedColumns = (0..<320).filter { x in (0..<height).contains { y in pixels[(y * 320 + x) * 4 + 3] > 0 } }
        let left = try XCTUnwrap(occupiedColumns.first)
        let right = try XCTUnwrap(occupiedColumns.last)
        XCTAssertEqual(Double(left + right) / 2, 160, accuracy: 2)
        let finished = render("x\\frac{1}{2}")
        let updated = try XCTUnwrap(flattenElements(finished.root).compactMap { $0 as? RichLatexElement }.last)
        XCTAssertFalse(updated.layout === block.layout)
        XCTAssertGreaterThan(updated.size.width, block.size.width)
        let invalidFinal = render("x\\frac{", streaming: false)
        XCTAssertEqual(flattenElements(invalidFinal.root).compactMap { $0 as? RichLatexElement }.count, 1)
    }

    func testFractionRuleDrawsWithTransparentInitialInk() throws {
        let formula = try XCTUnwrap(RichLatexLayout(latex: #"\frac{11111}{2}"#, pointSize: 32, isBlock: true, color: .black))
        let width = Int(formula.size.width)
        let height = Int(formula.size.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(UIColor.clear.cgColor)
        context.setStrokeColor(UIColor.clear.cgColor)
        context.translateBy(x: 0, y: formula.descent)
        formula.draw(in: context)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let widest: Int = (0..<height).map { y -> Int in
            (0..<width).filter { x in pixels[(y * width + x) * 4 + 3] > 0 }.count
        }.max() ?? 0
        XCTAssertGreaterThan(widest, width * 9 / 10)
    }

    func testCachedLatexLayoutUsesCurrentAppearanceWhenDrawing() throws {
        let color = UIColor { traits in traits.userInterfaceStyle == .dark ? .green : .red }
        let layout = try XCTUnwrap(RichLatexLayout(latex: "x", pointSize: 24, isBlock: false, color: color))
        let width = Int(ceil(layout.size.width))
        let height = Int(ceil(layout.size.height))

        func draw(using style: UIUserInterfaceStyle) throws -> (red: Int, green: Int) {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                layout.draw(in: context)
            }
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            return (red: stride(from: 0, to: width * height * 4, by: 4).reduce(0) { $0 + Int(pixels[$1]) },
                    green: stride(from: 0, to: width * height * 4, by: 4).reduce(0) { $0 + Int(pixels[$1 + 1]) })
        }

        let light = try draw(using: .light)
        let dark = try draw(using: .dark)
        XCTAssertGreaterThan(light.red, light.green)
        XCTAssertGreaterThan(dark.green, dark.red)
    }

    @MainActor
    func testBoxedBlockLatexHeightIsFullyMeasured() throws {
        let renderer = RichContentRenderer()
        let parsed = makeParser().parse(
            "\\[\n\\boxed{\\text{无法确定（可能收敛也可能发散）}}\n\\]",
            documentID: "boxed"
        )
        let snapshot = renderer.render(
            document: parsed.document, constrainedWidth: 350, configuration: .init(math: .iosMath)
        ).snapshot
        let formula = try XCTUnwrap(flattenElements(snapshot.root).compactMap { $0 as? RichLatexElement }.last)
        let layout = RichTextLayoutEngine().layout(
            snapshot: snapshot, constrainedTo: CGSize(width: 350, height: 1_000)
        )
        let run = try XCTUnwrap(layout.textRunBoxes.last)
        XCTAssertGreaterThanOrEqual(run.frame.height, formula.size.height)
    }

    func testInlineCasesAreNotClippedVertically() throws {
        let latex = try XCTUnwrap(RichLatexLayout(
            latex: #"x_n=\begin{cases}0,&n\text{为偶数}\\n,&n\text{为奇数}\end{cases}"#,
            pointSize: 17,
            isBlock: false,
            color: .black
        ))
        let run = RichLatexRun(layout: latex)
        let width = Int(ceil(run.width))
        let height = Int(ceil(run.ascent + run.descent))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        run.draw(in: context, baseline: CGPoint(x: 0, y: run.descent))

        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let occupiedRows = (0..<height).filter { y in
            (0..<width).contains { x in pixels[(y * width + x) * 4 + 3] > 0 }
        }
        let first = try XCTUnwrap(occupiedRows.first)
        let last = try XCTUnwrap(occupiedRows.last)
        XCTAssertGreaterThan(first, 0)
        XCTAssertGreaterThan(last - first, height * 3 / 4)
    }

    @MainActor
    func testOversizedInlineLatexFitsAvailableWidth() throws {
        let parsed = makeParser().parse(
            #"长行内公式：\(\lim\limits_{n\to\infty}\left(\dfrac{1}{\sqrt{n^2+1}}+\dfrac{1}{\sqrt{n^2+2}}+\cdots+\dfrac{1}{\sqrt{n^2+n}}\right)\)"#,
            documentID: "wide-inline-formula"
        )
        let snapshot = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 320,
            configuration: .init(math: .iosMath)
        ).snapshot
        let formula = try XCTUnwrap(flattenElements(snapshot.root).compactMap { $0 as? RichLatexElement }.first)
        let layout = RichTextLayoutEngine().layout(
            snapshot: snapshot,
            constrainedTo: CGSize(width: 320, height: 1_000)
        )
        let formulaRun = try XCTUnwrap(layout.textRunBoxes.last)
        let latexRun = try XCTUnwrap(
            formulaRun.text.attribute(RichLatexRun.attribute, at: 0, effectiveRange: nil) as? RichLatexRun
        )

        XCTAssertGreaterThan(formula.size.width, 320)
        XCTAssertLessThanOrEqual(latexRun.width, 320)
        XCTAssertLessThanOrEqual(formulaRun.frame.maxX, 320)
    }

    func testSingleTildesCoexistWithMathCodeAndLinks() {
        let source = #"中文 ~一~ and ~~二~~ `~code~` \(a~b~c\) [link](https://example.com/~user~)"#
        let nodes = flatten(makeParser().parse(source, documentID: "mixed").document.root)
        let text = nodes.compactMap { $0.content(as: RichTextContent.self) }
        XCTAssertTrue(text.contains { $0.text.contains("~一~") && !$0.style.strikethrough })
        XCTAssertTrue(text.contains { $0.text == "二" && $0.style.strikethrough })
        XCTAssertTrue(text.contains { $0.text == "~code~" && $0.style.code })
        XCTAssertTrue(nodes.contains { $0.content(as: RichMathContent.self)?.latex == "a~b~c" })
        XCTAssertTrue(nodes.contains { $0.content(as: RichLinkContent.self)?.href == "https://example.com/~user~" })
    }

    func testStrikethroughRequiresDoubleTilde() {
        let result = makeParser().parse("~single~ and ~~double~~", documentID: "document")
        let textNodes = flatten(result.document.root).compactMap { $0.content(as: RichTextContent.self) }

        XCTAssertTrue(textNodes.contains { $0.text.contains("~single~") && !$0.style.strikethrough })
        XCTAssertTrue(textNodes.contains { $0.text == "double" && $0.style.strikethrough })
    }

    @MainActor
    func testMarkdownTableUsesBuiltInScrollableAttachment() throws {
        let parsed = makeParser().parse(
            """
            | Name | Description | Status |
            | :--- | :---------- | -----: |
            | RichTextView | A deliberately long description that makes the table wider than its viewport. | Ready |
            """,
            documentID: "table"
        )
        let rendered = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 240,
            configuration: .standard
        )
        let layout = RichTextLayoutEngine().layout(snapshot: rendered.snapshot, constrainedTo: CGSize(width: 240, height: 500))
        let attachment = try XCTUnwrap(layout.attachmentRunBoxes.first?.element)
        let provider = try XCTUnwrap(attachment.provider as? RichTableViewProvider)
        let tableView = provider.makeView()
        tableView.frame = CGRect(origin: .zero, size: attachment.metrics.size)
        provider.updateView(tableView)
        tableView.layoutIfNeeded()
        let scrollView = try XCTUnwrap(tableView.subviews.compactMap { $0 as? UIScrollView }.first)

        XCTAssertTrue(rendered.unhandledNodeTypes.isEmpty)
        XCTAssertEqual(attachment.metrics.size.width, 240)
        XCTAssertGreaterThan(attachment.metrics.size.height, 70)
        XCTAssertTrue(scrollView.isScrollEnabled)
        XCTAssertGreaterThan(scrollView.contentSize.width, scrollView.bounds.width)
        XCTAssertEqual(
            attachment.copyText,
            "Name\tDescription\tStatus\nRichTextView\tA deliberately long description that makes the table wider than its viewport.\tReady"
        )
    }

    func testMarkdownTablePreservesAlignmentAndStableIdentityAcrossStreamingAppend() throws {
        let parser = makeParser()
        let initial = parser.parse(
            "| Left | Right |\n| :--- | ---: |\n| A | 1 |",
            documentID: "stream-table"
        )
        let updated = parser.parse(
            "| Left | Right |\n| :--- | ---: |\n| A | 1 |\n| B | 2 |",
            documentID: "stream-table",
            previousDocument: initial.document
        )
        let initialTable = try XCTUnwrap(flatten(initial.document.root).first { $0.type == .table })
        let updatedTable = try XCTUnwrap(flatten(updated.document.root).first { $0.type == .table })
        let cells = flatten(updatedTable).filter { $0.type == .tableCell }

        XCTAssertEqual(initialTable.id, updatedTable.id)
        XCTAssertGreaterThan(flatten(updatedTable).count, flatten(initialTable).count)
        XCTAssertEqual(cells.first?.content(as: RichTableCellContent.self)?.alignment, .left)
        XCTAssertEqual(cells.dropFirst().first?.content(as: RichTableCellContent.self)?.alignment, .right)
    }

    func testTableAfterBlockQuoteRemainsASeparateNode() {
        let parsed = makeParser().parse(
            """
            > A streamed quote.

            | Layer | Result |
            | :--- | ---: |
            | Parser | Stable IDs |
            """,
            documentID: "quote-followed-by-table"
        )
        let nodes = flatten(parsed.document.root)

        XCTAssertEqual(nodes.filter { $0.type == .blockQuote }.count, 1)
        XCTAssertEqual(nodes.filter { $0.type == .table }.count, 1)
    }

    @MainActor
    func testRightAlignedTableCellUsesTextWidthInsteadOfAlignmentOffset() throws {
        let parsed = makeParser().parse(
            "| Layer | Result |\n| :--- | ---: |\n| Parser | Stable IDs |",
            documentID: "right-aligned-table"
        )
        let rendered = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 320,
            configuration: .standard
        )
        let layout = RichTextLayoutEngine().layout(snapshot: rendered.snapshot, constrainedTo: CGSize(width: 320, height: 500))
        let attachment = try XCTUnwrap(layout.attachmentRunBoxes.first?.element)
        let provider = try XCTUnwrap(attachment.provider as? RichTableViewProvider)
        let model = provider.model
        let lastEdge = try XCTUnwrap(model.columnEdges.last)
        let rightColumnWidth = lastEdge - model.columnEdges[1]

        XCTAssertLessThan(rightColumnWidth, model.style.maximumColumnWidth)
        XCTAssertLessThan(rightColumnWidth, 140)
    }

    @MainActor
    func testInlineCodeAndFencedCodeUseDistinctPresentations() throws {
        let parsed = makeParser().parse(
            "Use `inlineCode` here.\n\n```swift\nlet value = 42\n```",
            documentID: "code"
        )
        let rendered = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 320,
            configuration: .standard,
            resolver: TestCodeResolver()
        )
        let source = flattenElements(rendered.snapshot.root)
        let block = try XCTUnwrap(source.compactMap { $0 as? RichCodeBlockElement }.first)
        let elements = source + flattenElements(block.resolve(width: 320))
        let inlineCode = try XCTUnwrap(elements.compactMap { $0 as? RichTextBadgeElement }.first {
            $0.attributedText.string == "inlineCode"
        })
        let highlightedCode = try XCTUnwrap(elements.compactMap { $0 as? RichTextElement }.first {
            $0.attributedText.string == "let value = 42"
        })

        XCTAssertNotNil(inlineCode.attributedText.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertEqual(inlineCode.cornerRadius, 4)
        XCTAssertEqual(inlineCode.borderWidth, 1)
        XCTAssertEqual(highlightedCode.copyText, "let value = 42")
        XCTAssertEqual(highlightedCode.maximumNumberOfLines, 15)
        XCTAssertEqual(highlightedCode.lineBreakMode, .byCharWrapping)
        XCTAssertEqual(
            (highlightedCode.attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.lineBreakMode,
            .byCharWrapping
        )
        XCTAssertTrue(elements.compactMap { $0 as? RichImageElement }.contains {
            $0.actionIdentifier.hasPrefix("copy-code:")
        })
        XCTAssertFalse(elements.contains { $0 is RichAttachmentElement })
        XCTAssertTrue(rendered.unhandledNodeTypes.isEmpty)
    }

    func testCodeCollapseUsesFinalContainerWidth() throws {
        let document = makeParser().parse("```swift\n" + String(repeating: "a", count: 300) + "\n```", documentID: "width").document
        let snapshot = RichContentRenderer().render(document: document, constrainedWidth: 500, configuration: .standard).snapshot
        let engine = RichTextLayoutEngine()
        func hasFooter(_ width: CGFloat) -> Bool {
            let layout = engine.layout(snapshot: snapshot, constrainedTo: CGSize(width: width, height: 600))
            return layout.interactiveRegions.contains { $0.action.legacyIdentifier.hasPrefix("code-block:") }
        }
        XCTAssertFalse(hasFooter(500))
        XCTAssertTrue(hasFooter(120))
    }

    func testCodeBlockInsideListItemKeepsBlockSpacing() throws {
        let parsed = makeParser().parse(
            "- 使用示例：\n\n  ```swift\n  let value = 42\n  ```",
            documentID: "list-code"
        )
        let rendered = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 320,
            configuration: .standard
        )
        let layout = RichTextLayoutEngine().layout(
            snapshot: rendered.snapshot,
            constrainedTo: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        )
        let label = try XCTUnwrap(layout.textRunBoxes.first)
        let codeBackground = try XCTUnwrap(layout.runBoxes.compactMap { $0 as? RichDecorationRunBox }.first {
            if case .borderedBackground = $0.decoration { return true }
            return false
        })

        XCTAssertEqual(codeBackground.frame.minY - label.frame.maxY, RichContentLayoutMetrics().blockSpacing)
        XCTAssertTrue(layout.attachmentRunBoxes.isEmpty)
    }

    @MainActor
    func testCopyCodeWritesFullMarkdownBlockAndDispatchesEvent() throws {
        let code = "\n" + (1...20).map { "    print(\($0))" }.joined(separator: "\n") + "\n"
        let document = makeParser().parse(
            "```swift\nother()\n```\n\n```swift\n\(code)\n```",
            documentID: "copy"
        ).document
        let block = try XCTUnwrap(flatten(document.root).last { $0.type == .codeBlock })
        let host = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        host.laysOutAsynchronously = false
        host.setContent(document)
        let action = RichAction(.copyCode(nodeID: block.id))
        let region = try XCTUnwrap(host.currentLayout?.interactiveRegions.first { $0.action == action })
        let rect = try XCTUnwrap(region.rects.first)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let pasteboard = isolatedCopyPasteboard(for: host)
        defer { UIPasteboard.remove(withName: pasteboard.name) }

        pasteboard.string = "before"
        host.handleContentTap(at: point)
        XCTAssertEqual(pasteboard.string, code)

        var events: [RichActionEvent] = []
        host.actionEventHandler = { _, event in
            XCTAssertEqual(pasteboard.string, code)
            events.append(event)
        }
        pasteboard.string = "before"
        host.handleContentTap(at: point)
        XCTAssertEqual(events, [region.event(trigger: .tap)])
    }

    @MainActor
    func testCopyCodeUpdatesGeneralPasteboardWithObservingDelegate() throws {
        final class Delegate: RichTextViewInteractionDelegate {
            var events: [RichActionEvent] = []
            func richView(_ richView: RichTextView, didTrigger event: RichActionEvent) {
                events.append(event)
            }
        }
        let code = "print(\"Hello from Markdown\")"
        let document = makeParser().parse("```swift\n\(code)\n```", documentID: "general-copy").document
        let host = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        host.laysOutAsynchronously = false
        host.setContent(document)
        let delegate = Delegate()
        host.interactionDelegate = delegate
        let region = try XCTUnwrap(host.currentLayout?.interactiveRegions.first)
        let rect = try XCTUnwrap(region.rects.first)
        let previousChangeCount = UIPasteboard.general.changeCount

        host.handleContentTap(at: CGPoint(x: rect.midX, y: rect.midY))

        XCTAssertGreaterThan(UIPasteboard.general.changeCount, previousChangeCount)
        XCTAssertEqual(delegate.events, [region.event(trigger: .tap)])
    }

    @MainActor
    func testDelegateCanInterceptCodeCopyWhileLegacyHandlerReceivesAction() throws {
        final class Delegate: RichTextViewInteractionDelegate {
            var copiedCode: String?
            var copiedID: String?
            func richView(_ richView: RichTextView, copyCode code: String, nodeID: String) -> Bool {
                copiedCode = code
                copiedID = nodeID
                return true
            }
        }

        let document = makeParser().parse("```swift\nlet a = 1\n```", documentID: "intercept").document
        let host = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        host.laysOutAsynchronously = false
        host.setContent(document)
        let block = try XCTUnwrap(flatten(document.root).first { $0.type == .codeBlock })
        let delegate = Delegate()
        host.interactionDelegate = delegate
        var identifiers: [String] = []
        host.actionHandler = { _, identifier in identifiers.append(identifier) }
        let rect = try XCTUnwrap(host.currentLayout?.interactiveRegions.first?.rects.first)
        let pasteboard = isolatedCopyPasteboard(for: host)
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.string = "before"

        host.handleContentTap(at: CGPoint(x: rect.midX, y: rect.midY))

        XCTAssertEqual(delegate.copiedCode, "let a = 1")
        XCTAssertEqual(delegate.copiedID, block.id)
        XCTAssertEqual(pasteboard.string, "before")
        XCTAssertEqual(identifiers, ["copy-code:\(block.id)"])
    }

    @MainActor
    func testCodeBlockCanRestoreHorizontalScrolling() throws {
        var configuration = RichTextView.Configuration()
        configuration.codeBlock.overflowBehavior = .horizontalScroll
        let parsed = makeParser().parse(
            "```swift\nlet value = aVeryLongExpressionThatNeedsHorizontalScrolling\n```",
            documentID: "scrolling-code"
        )
        let rendered = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 120,
            configuration: configuration
        )
        let layout = RichTextLayoutEngine().layout(snapshot: rendered.snapshot, constrainedTo: CGSize(width: 120, height: 500))
        let attachment = try XCTUnwrap(layout.attachmentRunBoxes.first?.element)
        XCTAssertEqual(configuration.codeBlock.overflowBehavior, .horizontalScroll)
        XCTAssertEqual(attachment.reuseIdentifier, RichCodeBlockViewProvider.reuseIdentifier)
        XCTAssertTrue(attachment.provider is RichCodeBlockViewProvider)

        let host = RichTextView(frame: CGRect(x: 0, y: 0, width: 120, height: 200))
        host.laysOutAsynchronously = false
        let node = try XCTUnwrap(flatten(parsed.document.root).first { $0.type == .codeBlock })
        func copyControl(in view: UIView) -> UIControl? {
            if let control = view as? UIControl, control.accessibilityLabel == "Copy" { return control }
            return view.subviews.lazy.compactMap { copyControl(in: $0) }.first
        }
        host.setContent(parsed.document, configuration: configuration)
        host.layoutIfNeeded()
        var event: RichActionEvent?
        host.actionEventHandler = { _, value in event = value }
        let pasteboard = isolatedCopyPasteboard(for: host)
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.string = "before"
        try XCTUnwrap(copyControl(in: host)).sendActions(for: .touchUpInside)
        XCTAssertEqual(pasteboard.string, "let value = aVeryLongExpressionThatNeedsHorizontalScrolling")
        XCTAssertEqual(event?.action, RichAction(.copyCode(nodeID: node.id)))

        let custom = RichAction(.custom("inspect-code", payload: ["language": "swift"]))
        host.setContent(RichContentDocument(id: "code", children: [
            RichContentNode(id: node.id, type: node.type, content: node.content, children: node.children, action: custom)
        ]), configuration: configuration)
        host.layoutIfNeeded()
        let region = try XCTUnwrap(host.currentLayout?.interactiveRegions.first)
        let control = try XCTUnwrap(copyControl(in: host))
        XCTAssertEqual(region.rects, [control.convert(control.bounds, to: host)])
        pasteboard.string = "before"
        control.sendActions(for: .touchUpInside)
        XCTAssertEqual(pasteboard.string, "before")
        XCTAssertEqual(event?.action, custom)
        XCTAssertEqual(event?.trigger, .tap)
        XCTAssertEqual(event?.rects, region.rects)
    }

    @MainActor
    func testLongCodeBlockFollowsTailWhileStreamingAndReturnsToHeadWhenComplete() throws {
        let lines = (0..<20).map { "line \($0)" }.joined(separator: "\n")
        let parser = makeParser()
        let renderer = RichContentRenderer()
        let open = parser.parse("```swift\n" + lines, documentID: "stream-code", streaming: true)
        let openContent = try XCTUnwrap(flatten(open.document.root).compactMap {
            $0.content(as: RichCodeBlockContent.self)
        }.last)
        let openSnapshot = renderer.render(
            document: open.document,
            constrainedWidth: 320,
            configuration: .standard,
            streaming: true
        ).snapshot
        let openLayout = RichTextLayoutEngine().layout(
            snapshot: openSnapshot,
            constrainedTo: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        )
        let streamedCode = try XCTUnwrap(openLayout.textRunBoxes.first { $0.text.string.contains("line 19") })

        XCTAssertTrue(openContent.isStreaming)
        XCTAssertFalse(streamedCode.text.string.contains("line 0"))
        XCTAssertEqual(streamedCode.layout.lines.count, 15)
        XCTAssertTrue(openLayout.attachmentRunBoxes.isEmpty)

        let closed = parser.parse("```swift\n" + lines + "\n```", documentID: "stream-code", streaming: true)
        let closedContent = try XCTUnwrap(flatten(closed.document.root).compactMap {
            $0.content(as: RichCodeBlockContent.self)
        }.last)
        let closedSnapshot = renderer.render(
            document: closed.document,
            constrainedWidth: 320,
            configuration: .standard,
            streaming: true
        ).snapshot
        let closedLayout = RichTextLayoutEngine().layout(
            snapshot: closedSnapshot,
            constrainedTo: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        )
        let completedCode = try XCTUnwrap(closedLayout.textRunBoxes.first { $0.text.string.contains("line 0") })
        let viewAll = try XCTUnwrap(closedLayout.textRunBoxes.first {
            $0.segments.contains { $0.actionIdentifier?.hasPrefix("code-block:") == true }
        })

        XCTAssertFalse(closedContent.isStreaming)
        XCTAssertEqual(completedCode.layout.lines.count, 15)
        XCTAssertTrue(viewAll.segments.first?.actionIdentifier?.hasPrefix("code-block:") == true)
        XCTAssertTrue(closedLayout.runBoxes.contains {
            guard let decoration = $0 as? RichDecorationRunBox,
                  case .verticalGradient = decoration.decoration else { return false }
            return true
        })

        let longLine = String(repeating: "abcdefghij", count: 20)
        let wrapped = parser.parse("```text\n" + longLine + "\n```", documentID: "wrapped-code")
        let wrappedSnapshot = renderer.render(
            document: wrapped.document,
            constrainedWidth: 120,
            configuration: .standard
        ).snapshot
        let wrappedLayout = RichTextLayoutEngine().layout(
            snapshot: wrappedSnapshot,
            constrainedTo: CGSize(width: 120, height: CGFloat.greatestFiniteMagnitude)
        )
        let wrappedCode = try XCTUnwrap(wrappedLayout.textRunBoxes.first { $0.text.string == longLine })
        XCTAssertGreaterThan(wrappedCode.layout.lines.count, 1)
        XCTAssertLessThanOrEqual(wrappedCode.frame.maxX, 120)
    }

    @MainActor
    func testMarkdownEntryPointRendersThroughUnifiedNodeTree() {
        let parsed = makeParser(imageSize: CGSize(width: 24, height: 20)).parse(
            "# Title\n\nText before ![Image](example://image) and after.",
            documentID: "markdown"
        )
        let rendered = RichContentRenderer().render(
            document: parsed.document,
            constrainedWidth: 320,
            configuration: .standard,
            resolver: TestImageResolver()
        )
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 1_000))
        view.laysOutAsynchronously = false
        view.isTextSelectionEnabled = true

        view.apply(rendered.snapshot)

        XCTAssertTrue(rendered.unhandledNodeTypes.isEmpty)
        XCTAssertEqual(view.currentSnapshot?.root.id, "markdown")
        XCTAssertGreaterThan(view.currentLayout?.contentSize.height ?? 0, 0)
        XCTAssertTrue(containsImage(rendered.snapshot.root))
        XCTAssertTrue(view.isTextSelectionEnabled)
    }

    private func highlighter(
        theme: RichCodeBlockStyle.Theme = .github, maximumCachedCodeBlocks: Int = 64
    ) -> RichSyntaxHighlighter {
        RichSyntaxHighlighter(theme: theme, font: RichCodeBlockStyle().font, maximumCachedCodeBlocks: maximumCachedCodeBlocks)
    }

    func testBuiltInCodeBlockHighlightingParsesSwiftAndFallsBackForUnknownLanguage() throws {
        let engine = highlighter()

        let presentation = try XCTUnwrap(engine.presentation(
            for: "let value = 42",
            language: "swift",
            nodeID: "built-in-code"
        ))

        XCTAssertEqual(presentation.attributedCode.string, "let value = 42")
        XCTAssertNotNil(presentation.attributedCode.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        XCTAssertNil(engine.presentation(
            for: "value",
            language: "unsupported-language",
            nodeID: "plain-code"
        ))
    }

    func testCodeFontFollowsConfigurationAcrossStreamingAndFullRenders() throws {
        let font = UIFont.monospacedSystemFont(ofSize: 19, weight: .medium)
        let config = RichTextView.Configuration(codeBlock: .init(theme: .github, font: font))
        let renderer = RichContentRenderer()
        func render(_ text: String, streaming: Bool) throws -> NSAttributedString {
            let document = makeParser().parse("```swift\n" + text + "\n```", documentID: "font").document
            let root = renderer.render(document: document, constrainedWidth: 320,
                                       configuration: config, streaming: streaming).snapshot.root
            return try XCTUnwrap(root.children.first as? RichCodeBlockElement).attributedCode
        }
        _ = try render("let ", streaming: true)
        let appended = try render("let value = 42", streaming: true)
        XCTAssertEqual(appended, try render("let value = 42", streaming: false))
        for offset in [0, appended.length - 1] {
            XCTAssertEqual(appended.attribute(.font, at: offset, effectiveRange: nil) as? UIFont, font)
        }
    }

    @MainActor
    func testCodeFontCoversPlainBlocksAndLargeSizesWithoutChangingInlineCode() throws {
        let font = UIFont.monospacedSystemFont(ofSize: 30, weight: .regular)
        var configuration = RichTextView.Configuration(codeBlock: .init(theme: .github, font: font))
        let document = makeParser().parse(
            "`inline`\n\n```swift\nlet x = 1\nlet y = 2\n```\n\n```unknown-lang\nx\ny\n```\n\n```\nx\ny\n```",
            documentID: "fonts"
        ).document
        let renderer = RichContentRenderer()
        func elements() -> [RichElement] {
            flattenElements(renderer.render(
                document: document, constrainedWidth: 320, configuration: configuration
            ).snapshot.root)
        }
        let rendered = elements()
        let inline = try XCTUnwrap(rendered.compactMap { $0 as? RichTextBadgeElement }.first)
        XCTAssertEqual(inline.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont, configuration.inlineCode.font)
        let blocks = rendered.compactMap { $0 as? RichCodeBlockElement }
        XCTAssertEqual(blocks.count, 3)
        for block in blocks {
            let text = block.attributedCode
            XCTAssertEqual(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont, font)
            let layout = try XCTUnwrap(RichCoreTextLayout(attributedText: text, constrainedWidth: 320))
            XCTAssertEqual(layout.lines.count, 2)
            let first = try XCTUnwrap(layout.lines.first)
            let last = try XCTUnwrap(layout.lines.last)
            XCTAssertGreaterThanOrEqual(last.frame.minY, first.frame.maxY - 1)
        }
        configuration = .standard
        let plain = try XCTUnwrap(elements().compactMap { $0 as? RichCodeBlockElement }.last)
        XCTAssertEqual(plain.attributedCode.attribute(.font, at: 0, effectiveRange: nil) as? UIFont,
                       UIFont.monospacedSystemFont(ofSize: 14, weight: .regular))
    }

    func testHighlightingUsesNativePalettesAndPreservesSource() throws {
        let code = "def greet():\n    return \"你好👋 <&>\""
        func render(_ theme: RichCodeBlockStyle.Theme) -> RichCodeBlockPresentation? {
            highlighter(theme: theme).presentation(for: code, language: " PY ", nodeID: "sample")
        }
        let light = try XCTUnwrap(render(.github))
        let dark = try XCTUnwrap(render(.init(name: "github-dark")))
        XCTAssertEqual(light.attributedCode.string, code)
        XCTAssertEqual(dark.attributedCode.string, code)
        XCTAssertNotNil(light.backgroundColor)
        XCTAssertNotEqual(light.backgroundColor, dark.backgroundColor)
        XCTAssertNotEqual(light.attributedCode.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
                          dark.attributedCode.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor)
        XCTAssertNil(render(.init(name: "missing-theme")))
        for theme in [RichCodeBlockStyle.Theme.github, .xcode, .monokai, .dracula] {
            XCTAssertNotNil(render(theme))
        }
    }

    func testHighlightingCacheSeparatesLanguagesEvictsOldBlocksAndClearsOnMemoryWarning() throws {
        let engine = highlighter(maximumCachedCodeBlocks: 1)
        func render(_ language: String) throws -> NSAttributedString {
            try XCTUnwrap(engine.presentation(
                for: "let value = 42", language: language, nodeID: "block"
            )).attributedCode
        }

        let first = try render("swift")
        XCTAssertTrue(first === (try render(" SwiftLang ")))
        XCTAssertFalse(first === (try render("python")))
        let rebuilt = try render("swift")
        XCTAssertFalse(rebuilt === first)
        XCTAssertEqual(first, rebuilt)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertFalse(rebuilt === (try render("swift")))
        XCTAssertNil(engine.presentation(for: "x", language: " ", nodeID: "empty"))
    }

    func testConcurrentBundledThemesRemainIsolated() throws {
        let engines = [highlighter(), highlighter(theme: .init(name: "github-dark"))]
        func render(_ index: Int) -> RichCodeBlockPresentation? {
            engines[index % 2].presentation(for: "let value = \(index)", language: "swift", nodeID: "concurrent")
        }
        let light = try XCTUnwrap(render(0)?.backgroundColor)
        let dark = try XCTUnwrap(render(1)?.backgroundColor)
        XCTAssertNotEqual(light, dark)
        DispatchQueue.concurrentPerform(iterations: 12) { iteration in
            let index = iteration + 2
            let block = render(index)
            XCTAssertEqual(block?.backgroundColor, index.isMultiple(of: 2) ? light : dark)
            XCTAssertEqual(block?.attributedCode.string, "let value = \(index)")
        }
    }

    func testStreamingHighlightingMatchesFullRenderingAcrossAppendsAndEdits() throws {
        let theme = RichCodeBlockStyle.Theme(name: "github-dark")
        let engine = highlighter(theme: theme, maximumCachedCodeBlocks: 2)
        let full = highlighter(theme: theme)

        func verify(_ code: String, _ language: String, _ id: String = "snippet") throws {
            let actual = try XCTUnwrap(engine.presentation(
                for: code, language: language, nodeID: id, streaming: true
            ))
            let expected = try XCTUnwrap(full.presentation(
                for: code, language: language, nodeID: id
            ))
            XCTAssertTrue(actual.attributedCode.string.utf8.elementsEqual(code.utf8))
            XCTAssertEqual(actual.attributedCode, expected.attributedCode)
            XCTAssertEqual(actual.backgroundColor, expected.backgroundColor)
        }

        var code = ""
        for chunk in ["let", " x = ", "42\n", "// e", "\u{301}", " 👩", "\u{200D}💻", "\r", "\n", "let y = \"", "你好", "\""] {
            code += chunk
            try verify(code, "swiftlang")
            try verify("def greet():\n    return 42", "python3", "other")
        }
        try verify(code.replacingOccurrences(of: "e\u{301}", with: "é"), "swift")
        try verify("let x", "swift")
        try verify("let x = true", "javascript")
        try verify("let x = true", "swift")
        try verify("fn main() {", "rust")
        try verify("fn main() { println!(\"ok\"); }", "rust")
        XCTAssertNil(engine.presentation(
            for: code, language: "unsupported-language", nodeID: "snippet", streaming: true
        ))
    }

    func testStreamingCacheReleasesStateAndKeepsFinalSnapshotSeparate() throws {
        let engine = highlighter(maximumCachedCodeBlocks: 2)
        func render(_ id: String, streaming: Bool = true) throws -> NSAttributedString {
            try XCTUnwrap(engine.presentation(
                for: "let price = 42", language: "swift", nodeID: id, streaming: streaming
            )).attributedCode
        }
        let first = try render("one")
        XCTAssertTrue(first === (try render("one")))
        let second = try render("two")
        XCTAssertFalse(first === second)
        XCTAssertNil(engine.presentation(for: "x", language: "unknown-lang", nodeID: "one", streaming: true))
        XCTAssertTrue(second === (try render("two")))
        let restarted = try render("one")
        XCTAssertFalse(first === restarted)
        let final = try render("one", streaming: false)
        XCTAssertEqual(final, restarted)
        XCTAssertFalse(restarted === (try render("one")))
        let cached = try render("one")
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertFalse(cached === (try render("one")))
        let afterWarning = try render("one")
        _ = try render("two")
        _ = try render("three")
        XCTAssertFalse(afterWarning === (try render("one")))
    }

    func testExplicitResolverPrecedesConfiguredTheme() throws {
        let document = makeParser().parse("```swift\nlet value = 42\n```", documentID: "resolver").document
        let root = RichContentRenderer().render(
            document: document, constrainedWidth: 320,
            configuration: .init(codeBlock: .init(theme: .github)), resolver: TestCodeResolver()
        ).snapshot.root
        let block = try XCTUnwrap(root.children.first as? RichCodeBlockElement)
        XCTAssertEqual(block.attributedCode.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .systemPink)
    }

    @MainActor
    private func isolatedCopyPasteboard(for host: RichTextView) -> UIPasteboard {
        XCTAssertEqual(host.codeCopyPasteboard.name, UIPasteboard.Name.general)
        // Hostless SwiftPM tests can write the general pasteboard, but iOS restricts reading it.
        let pasteboard = UIPasteboard.withUniqueName()
        host.codeCopyPasteboard = pasteboard
        return pasteboard
    }

    private func makeParser(
        imageSize: CGSize = CGSize(width: 24, height: 24)
    ) -> RichMarkdownParser {
        RichMarkdownParser(imageSize: imageSize)
    }

    private func containsImage(_ element: RichElement) -> Bool {
        if element is RichImageElement { return true }
        return (element as? RichContainerElement)?.children.contains(where: containsImage) == true
    }

    private func flattenElements(_ element: RichElement) -> [RichElement] {
        [element] + element.children.flatMap(flattenElements)
    }

    private final class TestImageResolver: RichContentPresentationResolving {
        let inputs = false
        func imageSource(
            for node: RichContentNode,
            content: RichImageContent
        ) -> RichImageSource? {
            RichImageSource(identifier: content.source, image: UIImage(systemName: "photo"))
        }
    }

    private final class TestCodeResolver: RichContentPresentationResolving {
        let inputs = false
        func codeBlockPresentation(
            for node: RichContentNode,
            content: RichCodeBlockContent,
            code: String,
            context: RichContentRenderContext
        ) -> RichCodeBlockPresentation? {
            RichCodeBlockPresentation(
                attributedCode: NSAttributedString(
                    string: code,
                    attributes: [.foregroundColor: UIColor.systemPink]
                )
            )
        }
    }

    private func flatten(_ node: RichContentNode) -> [RichContentNode] {
        [node] + node.children.flatMap(flatten)
    }
}

extension RichMarkdownParserTests {
    func testStreamWithoutPreviewsMatchesFullParseAtEveryCharacter() {
        let source = """
        # 中文 👩🏽‍💻

        **bold** [link][ref]

        | A | B |
        |---|---|
        | 1 | 2 |

        [ref]: https://example.org

        > ~~~swift
        > x

        tail
        """
        var stream = RichMarkdownStream(documentID: "doc", imageSize: CGSize(width: 24, height: 24), previews: [])
        let parser = makeParser()
        var prefix = ""
        var reused = false
        for character in source {
            prefix.append(character)
            let final = prefix == source
            let update = stream.append(String(character), isFinal: final)
            reused = reused || update.replaceFrom > 0
            let full = parser.parse(prefix, documentID: "doc", streaming: !final).document
            let actual = flatten(update.document.root)
            let expected = flatten(full.root)
            XCTAssertEqual(actual.map(\.id), expected.map(\.id), prefix)
            for (a, b) in zip(actual, expected) {
                XCTAssertEqual(a.type, b.type, prefix)
                XCTAssertEqual(a.action, b.action, prefix)
                XCTAssertTrue(a.content.matches(b.content), prefix)
            }
        }
        XCTAssertTrue(reused)
    }

    func testStreamFinalizesCommittedNestedFenceWithoutReplayingLaterChunks() {
        var stream = RichMarkdownStream(documentID: "doc", imageSize: CGSize(width: 24, height: 24))
        _ = stream.append("> ~~~swift\n> x\n\nparagraph\n\n")
        _ = stream.append("# Next\n\n")
        let typing = stream.append("more")
        XCTAssertGreaterThan(typing.replaceFrom, 0)
        let final = stream.append("", isFinal: true)
        XCTAssertEqual(final.replaceFrom, 0)
        XCTAssertEqual(typing.document.plainText, final.document.plainText)
        func states(_ document: RichContentDocument) -> [Bool] {
            flatten(document.root).compactMap { $0.content(as: RichCodeBlockContent.self)?.isStreaming }
        }
        XCTAssertEqual(states(typing.document), [true])
        XCTAssertEqual(states(final.document), [false])
    }

    func testIncrementalLayoutMatchesFullLayoutAfterSuffixChanges() throws {
        let session = RichTextLayoutEngine.IncrementalSession()
        let renderer = RichContentRenderer()
        let config = RichTextViewConfiguration.standard
        let parser = makeParser()
        var initial: RichRunBox?
        for (tail, width) in [("~~~swift\nlet x = 1\n~~~", 320), ("- first\n- second", 320),
                              ("| A | B |\n|---|---|\n| 1 | 2 |", 320), ("", 320), ("end", 160)] {
            let document = parser.parse("# Title\n\n[link](https://example.org)\n\n" + tail, documentID: "doc").document
            let size = CGSize(width: width, height: Int.max)
            let snapshot = renderer.render(document: document, constrainedWidth: size.width, configuration: config).snapshot
            let layout = session.layout(snapshot: snapshot, constrainedTo: size)
            let full = RichTextLayoutEngine().layout(snapshot: snapshot, constrainedTo: size)
            XCTAssertEqual(layout.contentSize, full.contentSize)
            XCTAssertEqual(layout.runBoxes.map(\.id), full.runBoxes.map(\.id))
            XCTAssertEqual(layout.runBoxes.map(\.frame), full.runBoxes.map(\.frame))
            XCTAssertEqual(layout.textRunBoxes.map(\.globalRange), full.textRunBoxes.map(\.globalRange))
            XCTAssertEqual(layout.attachmentRunBoxes.map(\.globalRange), full.attachmentRunBoxes.map(\.globalRange))
            XCTAssertEqual(layout.lines.map(\.frame), full.lines.map(\.frame))
            XCTAssertEqual(layout.interactiveRegions, full.interactiveRegions)
            XCTAssertEqual(layout.codeBlockTextByID, full.codeBlockTextByID)
            let first = try XCTUnwrap(layout.runBoxes.first)
            if let initial {
                XCTAssertEqual(initial === first, width == 320)
            } else {
                initial = first
            }
        }
    }
}

extension RichMarkdownParserTests {
    func testStreamImagePreviewDefersLoadingUntilDestinationCloses() throws {
        let size = CGSize(width: 28, height: 28)
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
        let renderer = RichContentRenderer()
        let resolver = TestImageResolver()
        var pendingID: String?
        _ = stream.append("前文 !")
        for chunk in ["[", "中文", "]", "(https://example.org/", "a(b)", ".png", " \"title) here\""] {
            let update = stream.append(chunk)
            let image = try XCTUnwrap(flatten(update.document.root).first { $0.type == .image })
            let content = try XCTUnwrap(image.content(as: RichImageContent.self))
            XCTAssertTrue(content.isPlaceholder)
            XCTAssertEqual(content.source, "")
            XCTAssertEqual(content.size, size)
            XCTAssertFalse(update.document.plainText.contains("https"))
            let snapshot = renderer.render(document: update.document, constrainedWidth: 320,
                configuration: .standard, resolver: resolver, streaming: true).snapshot
            let element = try XCTUnwrap(snapshot.element(withID: image.id) as? RichImageElement)
            XCTAssertFalse(element.source.loadsRemotely)
            XCTAssertTrue(RichTextLayoutEngine.shared.layout(snapshot: snapshot,
                constrainedTo: CGSize(width: 320, height: 500)).remoteImageSources.isEmpty)
            pendingID = image.id
        }
        let completed = stream.append(") 后文").document
        let image = try XCTUnwrap(flatten(completed.root).first { $0.type == .image })
        let content = try XCTUnwrap(image.content(as: RichImageContent.self))
        XCTAssertEqual(image.id, pendingID)
        XCTAssertFalse(content.isPlaceholder)
        XCTAssertEqual(content.source, "https://example.org/a(b).png")
        XCTAssertEqual(content.size, size)
        XCTAssertTrue(completed.plainText.hasSuffix(" 后文"))
    }

    func testStreamImagePreviewRespectsContextAndFinalText() {
        let size = CGSize(width: 24, height: 24)
        for text in ["\\![alt](ht", "~~~swift\n![alt](ht", "`![alt](ht`", "![alt] text", "![alt\ntext"] {
            var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
            let result = stream.append(text).document
            XCTAssertFalse(result.root.containsNode(ofType: .image), text)
            XCTAssertEqual(result.plainText, makeParser().parse(text, documentID: "doc").plainText)
        }
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
        var code = RichMarkdownStream(documentID: "code", imageSize: size)
        for c in "``a ` ![alt](https://host)``" {
            XCTAssertFalse(code.append(String(c)).document.root.containsNode(ofType: .image))
        }
        let source = "![ok](one) and ![unfinished](https://host"
        let preview = stream.append(source).document
        XCTAssertEqual(flatten(preview.root).compactMap { $0.content(as: RichImageContent.self)?.isPlaceholder }, [false, true])
        let final = stream.append("", isFinal: true).document
        XCTAssertEqual(final.plainText, makeParser().parse(source, documentID: "doc").plainText)
        var literal = RichMarkdownStream(documentID: "doc", imageSize: size, previewsImages: false)
        XCTAssertEqual(literal.append(source).document.plainText, final.plainText)
    }
}
#endif
