import XCTest
#if os(macOS)
import AppKit
private final class TestLabel: NSTextField {
    var text: String {
        get { stringValue }
        set { stringValue = newValue }
    }
}
#else
import UIKit
private typealias TestLabel = UILabel
#endif
import MarkdownSyntax
import RichTextView
import RichTextViewMarkdown

@MainActor
final class RichMarkdownConvenienceTests: XCTestCase {
    func testParserAndStreamDefaults() {
        let parsed = RichMarkdownParser().parse("Hello **world**")
        XCTAssertEqual(parsed.plainText, "Hello world")
        XCTAssertEqual(parsed.document.root.id, "markdown")

        var stream = RichMarkdownStream()
        let first = stream.append("Hello ")
        let final = stream.append("**world**", isFinal: true)
        XCTAssertEqual(first.document.plainText, "Hello")
        XCTAssertEqual(final.document.plainText, "Hello world")
    }

    private func renderedText(in view: RichTextView) -> String {
        view.currentLayout?.textRunBoxes.map(\.text.string).joined(separator: "\n") ?? ""
    }

    func testSetMarkdownConvenienceDisplaysDocument() {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        view.laysOutAsynchronously = false

        let result = view.setMarkdown("# Title\n\nBody with **bold**")
        XCTAssertEqual(result.plainText, "Title\nBody with bold")
        XCTAssertNotNil(view.currentLayout)
        let rendered = renderedText(in: view)
        XCTAssertTrue(rendered.contains("Title"))
        XCTAssertTrue(rendered.contains("Body with bold"))
    }

    func testImmediateMarkdownStreamSessionCompletesAndDisablesAnimation() async {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let finished = expectation(description: "stream finishes")
        var updates: [RichMarkdownStreamUpdate] = []

        let session = view.makeMarkdownStream { update in
            updates.append(update)
            if update.isComplete {
                finished.fulfill()
            }
        }
        XCTAssertTrue(view.animatesStreamingChanges)

        session.append("Hello [link](https://example.")
        session.append("com)")
        session.finish()

        await fulfillment(of: [finished], timeout: 3.0)

        XCTAssertTrue(session.isComplete)
        XCTAssertFalse(view.animatesStreamingChanges)
        XCTAssertEqual(updates.last?.document.plainText, "Hello link")
        XCTAssertEqual(renderedText(in: view), "Hello link")
    }

    func testStreamBuffersUntilNonZeroWidthIsProvided() async {
        let view = RichTextView(frame: .zero)
        let finished = expectation(description: "stream renders after width is set")

        let session = view.makeMarkdownStream { update in
            if update.isComplete {
                finished.fulfill()
            }
        }

        session.append("Deferred ")
        session.finish("**layout**")
        XCTAssertFalse(session.isComplete)

        session.updateLayout(constrainedWidth: 280)
        await fulfillment(of: [finished], timeout: 3.0)

        XCTAssertEqual(view.currentLayout?.constrainedSize.width, 280)
        XCTAssertEqual(renderedText(in: view), "Deferred layout")
    }

    func testTypewriterMarkdownStreamSessionCompletes() async {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let finished = expectation(description: "typewriter finishes")
        var frameCount = 0

        let options = RichMarkdownStreamOptions(
            pacing: .typewriter(unitsPerSecond: 200, maximumStep: 4)
        )
        let session = view.makeMarkdownStream(options: options) { update in
            frameCount += 1
            if update.isComplete {
                finished.fulfill()
            }
        }

        session.append("Hello **stream**")
        session.finish()

        await fulfillment(of: [finished], timeout: 3.0)

        XCTAssertGreaterThanOrEqual(frameCount, 1)
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(renderedText(in: view), "Hello stream")
    }

    func testCancelledStreamStopsUpdating() async {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        var receivedUpdateAfterCancel = false

        let session = view.makeMarkdownStream { _ in
            receivedUpdateAfterCancel = true
        }
        session.cancel()
        session.append("Ignored")
        session.finish()

        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue(session.isCancelled)
        XCTAssertFalse(session.isComplete)
        XCTAssertFalse(view.animatesStreamingChanges)
        XCTAssertFalse(receivedUpdateAfterCancel)
    }

    func testStatelessBuilderOmitsInputsAndWorksWithSetContentRegistry() {
        struct CardContent: RichContentNodeContent {
            let title: String
        }
        struct StatelessCardBuilder: RichContentElementBuilding {
            let nodeType = RichContentNodeType(rawValue: "stateless-card")
            func build(
                node: RichContentNode,
                children: [RichElement],
                context: RichContentRenderContext
            ) -> RichElement? {
                guard let content = node.content(as: CardContent.self) else { return nil }
                return RichTextElement(
                    id: node.id,
                    attributedText: NSAttributedString(string: content.title),
                    display: .block
                )
            }
        }

        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        view.laysOutAsynchronously = false
        let registry = RichContentElementBuilderRegistry.standard.registering(StatelessCardBuilder())
        let doc = RichContentDocument(
            id: "custom-doc",
            children: [
                RichContentNode(
                    id: "card-1",
                    type: RichContentNodeType(rawValue: "stateless-card"),
                    content: CardContent(title: "Hello Custom")
                )
            ]
        )

        view.setContent(doc, registry: registry)
        XCTAssertEqual(renderedText(in: view), "Hello Custom")
    }

    func testClosureAndViewNodeRegistrationWithSetContent() {
        struct BadgeContent: RichContentNodeContent {
            let label: String
        }
        let badgeType = RichContentNodeType(rawValue: "custom-badge")
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        view.laysOutAsynchronously = false

        var updatedLabels: [String] = []
        let registry = RichContentElementBuilderRegistry.standard.registeringView(
            badgeType,
            content: BadgeContent.self,
            display: .block,
            copyText: { $0.label },
            size: { _, context in CGSize(width: context.constrainedWidth, height: 44) },
            makeView: { TestLabel() },
            updateView: { label, content in
                label.text = content.label
                updatedLabels.append(content.label)
            }
        )

        let doc = RichContentDocument(
            id: "badge-doc",
            children: [
                RichContentNode(id: "badge-1", type: badgeType, content: BadgeContent(label: "Verified"))
            ]
        )

        view.setContent(doc, registry: registry)
        XCTAssertEqual(view.currentLayout?.attachmentRunBoxes.count, 1)
        XCTAssertEqual(view.currentLayout?.attachmentRunBoxes.first?.element.copyText, "Verified")
        XCTAssertEqual(updatedLabels, ["Verified"])

        // Resize view and verify automatic relayout preserves the custom registry.
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        #if os(macOS)
        view.layoutSubtreeIfNeeded()
        #else
        view.layoutIfNeeded()
        #endif
        XCTAssertEqual(view.currentLayout?.constrainedSize.width, 200)
        XCTAssertEqual(view.currentLayout?.attachmentRunBoxes.first?.element.metrics.size.width, 200)
    }

    func testCJKFriendlyEmphasisOptionInParserAndStream() async {
        let source = "我按默认的**开发测试包（buildType=106）**尝试了"
        let defaultView = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        defaultView.laysOutAsynchronously = false
        let defaultResult = defaultView.setMarkdown(source)
        XCTAssertEqual(defaultResult.plainText, source)

        let cjkOptions: MarkdownOptions = [.standard, .cjkFriendlyEmphasis]
        let cjkView = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        cjkView.laysOutAsynchronously = false
        let cjkResult = cjkView.setMarkdown(source, markdownOptions: cjkOptions)
        XCTAssertEqual(cjkResult.plainText, "我按默认的开发测试包（buildType=106）尝试了")

        var stream = RichMarkdownStream(markdownOptions: cjkOptions)
        let update = stream.append(source, isFinal: true)
        XCTAssertEqual(update.document.plainText, "我按默认的开发测试包（buildType=106）尝试了")

        let finished = expectation(description: "cjk stream finishes")
        let session = cjkView.makeMarkdownStream(
            options: RichMarkdownStreamOptions(markdownOptions: cjkOptions)
        ) { frame in
            if frame.isComplete { finished.fulfill() }
        }
        session.append("我按默认的**开发测试包")
        session.finish("（buildType=106）**尝试了")
        await fulfillment(of: [finished], timeout: 3.0)
        XCTAssertEqual(renderedText(in: cjkView), "我按默认的开发测试包（buildType=106）尝试了")
    }

    func testTypewriterCompletionAppliesPendingWidthUpdateAndDiscardsStaleLayout() async {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let finished = expectation(description: "typewriter finishes with updated width")
        var updates: [RichMarkdownStreamUpdate] = []
        var didResize = false

        let options = RichMarkdownStreamOptions(
            pacing: .typewriter(unitsPerSecond: 200, maximumStep: 4)
        )
        var session: RichMarkdownStreamSession?
        session = view.makeMarkdownStream(options: options) { update in
            updates.append(update)
            if !didResize, !update.isComplete {
                didResize = true
                session?.updateLayout(constrainedWidth: 160)
            }
            if update.isComplete {
                finished.fulfill()
            }
        }

        session?.append("Alpha beta gamma delta epsilon zeta eta theta")
        session?.finish()

        await fulfillment(of: [finished], timeout: 3.0)

        XCTAssertTrue(didResize)
        XCTAssertEqual(session?.isComplete, true)
        XCTAssertFalse(view.animatesStreamingChanges)
        XCTAssertEqual(updates.last?.layout.constrainedSize.width, 160)
        XCTAssertEqual(view.currentLayout?.constrainedSize.width, 160)
        XCTAssertTrue(updates.filter(\.isComplete).allSatisfy { $0.layout.constrainedSize.width == 160 })
    }

    func testStreamSessionSkipsUnchangedVisibleContentAndRefreshesEqualLengthChanges() async throws {
        let docA = RichContentDocument(id: "d", children: [.paragraph(id: "p", text: "abc")])
        let docB = RichContentDocument(id: "d", children: [.paragraph(id: "p", text: "abd")])
        let docBold = RichContentDocument(id: "d", children: [.paragraph(id: "p", text: "abc", style: RichTextStyle(bold: true))])
        let docAction = RichContentDocument(id: "d", children: [
            RichContentNode(id: "p", type: .paragraph, children: [
                RichContentNode(id: "t", type: .text, content: RichTextContent(text: "abc"), action: RichAction(.custom("tap")))
            ])
        ])
        XCTAssertEqual(docA, RichContentDocument(id: "d", children: [.paragraph(id: "p", text: "abc")]))
        XCTAssertNotEqual(docA, docB)
        XCTAssertNotEqual(docA, docBold)
        XCTAssertNotEqual(docA, docAction)

        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        var updates: [RichMarkdownStreamUpdate] = []
        let firstUpdate = expectation(description: "first preview update")
        let linkClosed = expectation(description: "link closed update")
        let finished = expectation(description: "stream finishes")

        let session = view.makeMarkdownStream { update in
            updates.append(update)
            if updates.count == 1 {
                firstUpdate.fulfill()
            } else if !update.isComplete, update.document.root.containsNode(ofType: .link) {
                linkClosed.fulfill()
            }
            if update.isComplete {
                finished.fulfill()
            }
        }

        session.append("[Click](https://exa")
        await fulfillment(of: [firstUpdate], timeout: 3.0)
        XCTAssertEqual(updates.last?.document.plainText, "Click")

        session.append("mple.com/path")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(updates.count, 1)

        session.append(")")
        await fulfillment(of: [linkClosed], timeout: 3.0)
        XCTAssertEqual(updates.last?.document.plainText, "Click")
        XCTAssertFalse(try XCTUnwrap(view.currentLayout).interactiveRegions.isEmpty)

        session.finish()
        await fulfillment(of: [finished], timeout: 3.0)
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(updates.last?.isComplete, true)
    }
}
