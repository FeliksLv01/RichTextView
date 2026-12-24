#if canImport(UIKit)
import XCTest
import UIKit
@testable import RichTextView
import RichTextViewMarkdown

final class RichMarkdownPreviewTests: XCTestCase {
    private let size = CGSize(width: 24, height: 24)

    private func flatten(_ node: RichContentNode) -> [RichContentNode] {
        [node] + node.children.flatMap(flatten)
    }

    private func preview(_ text: String, options: RichMarkdownPreviews = .all) -> RichContentDocument {
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size, previews: options)
        return stream.append(text).document
    }

    func testLinkHasNoPartialDestinationOrInteractiveRegion() {
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
        let renderer = RichContentRenderer()
        func regions(_ document: RichContentDocument) -> [RichInteractiveRegion] {
            let snapshot = renderer.render(document: document, constrainedWidth: 300,
                configuration: .standard, streaming: true).snapshot
            return RichTextLayoutEngine.shared.layout(snapshot: snapshot,
                constrainedTo: CGSize(width: 300, height: 500)).interactiveRegions
        }
        for (chunk, visible) in [("前文 [文", "前文 文"), ("档]", "前文 文档"), ("(https://", "前文 文档"),
                                 ("example.org/a(b)", "前文 文档"), (" \"A) title\"", "前文 文档")] {
            let doc = stream.append(chunk).document
            XCTAssertEqual(doc.plainText, visible)
            XCTAssertFalse(doc.root.containsNode(ofType: .link))
            XCTAssertTrue(regions(doc).isEmpty)
        }
        let doc = stream.append(") 继续").document
        XCTAssertEqual(doc.plainText, "前文 文档 继续")
        XCTAssertEqual(regions(doc).first?.action, RichAction(.link(URL(string: "https://example.org/a(b)")!)))
        XCTAssertEqual(preview("[a](ht", options: [.images]).plainText, "[a](ht")
    }

    func testReferenceWaitsForDefinitionAndUnchangedURLsReuseVisiblePrefix() {
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
        _ = stream.append("[site](http")
        let waiting = stream.append("s://example.org")
        XCTAssertEqual(waiting.replaceFrom, waiting.document.root.children.count)
        XCTAssertEqual(waiting.document.plainText, "site")
        XCTAssertEqual(preview("[site][ref").plainText, "site")
        XCTAssertEqual(preview("[ends in \\").plainText, "ends in \\")
        var references = RichMarkdownStream(documentID: "doc", imageSize: size)
        let unfinished = references.append("[site][ref]\n\n[ref]: https://exam")
        XCTAssertFalse(unfinished.document.root.containsNode(ofType: .link))
        let complete = references.append("ple.org\n")
        XCTAssertEqual(complete.replaceFrom, 0)
        XCTAssertTrue(complete.document.root.containsNode(ofType: .link))
    }

    func testInlinePreviewsAndEscapes() throws {
        for (source, value, flag) in [
            ("**bold", "bold", \RichTextStyle.bold), ("__bold_", "bold", \.bold),
            ("*italic", "italic", \.italic), ("_italic", "italic", \.italic),
            ("~~old", "old", \.strikethrough), ("`**literal", "**literal", \.code),
            ("``a ` b", "a ` b", \.code), ("**[label](ht", "label", \.bold)
        ] {
            let doc = preview(source)
            let text = try XCTUnwrap(flatten(doc.root).compactMap { $0.content(as: RichTextContent.self) }.last)
            XCTAssertEqual(text.text, value, source)
            XCTAssertTrue(text.style[keyPath: flag], source)
        }
        XCTAssertEqual(preview("file_name_v2").plainText, "file_name_v2")
        XCTAssertEqual(preview("a < b").plainText, "a < b")
        XCTAssertEqual(preview("before <span class=\"no").plainText, "before")
        XCTAssertEqual(preview("\\[literal](ht").plainText, "[literal](ht")
        XCTAssertEqual(preview("hello \\*literal").plainText, "hello *literal")
        XCTAssertEqual(preview("a [link](url) and [next](ht").plainText, "a link and next")
        XCTAssertEqual(preview("**start", options: []).plainText, "**start")
    }

    func testPartialFencedCodeStaysLiteralAndEndsOnRealCloser() {
        for (prefix, fence) in [("", "```"), ("> ", "~~~"), ("- ", "```")] {
            let indent = prefix == "- " ? "  " : prefix
            var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
            let payload = "let x = \"![x](url) [link](url) **bold \\(x\""
            let first = stream.append(prefix + fence + "swift\n" + indent + payload).document
            let code = flatten(first.root).first { $0.type == .codeBlock }
            XCTAssertEqual(code?.content(as: RichCodeBlockContent.self)?.language, "swift")
            XCTAssertEqual(code?.content(as: RichCodeBlockContent.self)?.isStreaming, true)
            XCTAssertEqual(code?.plainText.trimmingCharacters(in: .newlines), payload)
            XCTAssertFalse(first.root.containsNode(ofType: .image))
            XCTAssertFalse(first.root.containsNode(ofType: .link))
            let partial = stream.append("\n" + indent + fence.prefix(2)).document
            XCTAssertEqual(flatten(partial.root).first { $0.type == .codeBlock }?.plainText, code?.plainText)
            let closed = stream.append(String(fence.suffix(1))).document
            XCTAssertEqual(flatten(closed.root).compactMap { $0.content(as: RichCodeBlockContent.self)?.isStreaming }, [false])
            XCTAssertEqual(stream.append("\n\n[after](ht").document.root.children.last?.plainText, "after")
        }
    }

    func testBlockAndMathPreviews() {
        for text in ["\\(x^2", "$$\nx^2", "\\[\nx^2"] {
            let math = flatten(preview(text).root).compactMap { $0.content(as: RichMathContent.self) }
            XCTAssertEqual(math.first?.latex, "x^2", text)
        }
        XCTAssertTrue(preview("- **item").root.containsNode(ofType: .bulletedList))
        XCTAssertTrue(preview("1. [item](ht").root.containsNode(ofType: .numberedList))
        XCTAssertEqual(preview("> [label](ht").plainText, "label")
        XCTAssertEqual(preview("## **heading").plainText, "heading")
        XCTAssertEqual(preview("1.").plainText, "")
        var table = RichMarkdownStream(documentID: "doc", imageSize: size)
        for chunk in ["| Name | Value |", "\n|--", "-|---|\n| a |", " b |"] {
            XCTAssertTrue(table.append(chunk).document.root.containsNode(ofType: .table), chunk)
        }
    }

    func testFinalResultAndReplacementIndicesAcrossChunkBoundaries() {
        let input = """
        # **中文** 👩🏽‍💻

        [ref][r] and ![alt](https://example.org/x) and [link](url)

        - `inline`
        - *nested* ~~old~~

        > ~~~swift
        > let text = "[not](url)"
        > ~~~

        | A | B |
        |---|---|
        | **x** | \\(y\\) |

        [r]: https://example.org

        unfinished [link](https://host
        """
        let expected = RichMarkdownParser(imageSize: size).parse(input, documentID: "doc").document
        for stride in [1, 2, 7, 37, 128, 1024] {
            var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
            var remaining = input[...]
            var prior: [RichContentNode] = []
            while !remaining.isEmpty {
                let chunk = remaining.prefix(stride)
                remaining = remaining.dropFirst(chunk.count)
                let update = stream.append(String(chunk))
                let nodes = update.document.root.children
                XCTAssertLessThanOrEqual(update.replaceFrom, min(prior.count, nodes.count))
                XCTAssertEqual(prior.prefix(update.replaceFrom).map(\.plainText), nodes.prefix(update.replaceFrom).map(\.plainText))
                XCTAssertFalse(update.document.plainText.contains("pending-"))
                prior = nodes
            }
            let result = stream.append("", isFinal: true).document
            let actual = flatten(result.root)
            let full = flatten(expected.root)
            XCTAssertEqual(actual.map(\.id), full.map(\.id))
            for (a, b) in zip(actual, full) {
                XCTAssertEqual(a.type, b.type)
                XCTAssertEqual(a.action, b.action)
                XCTAssertTrue(a.content.matches(b.content))
            }
        }
    }
}
#endif
