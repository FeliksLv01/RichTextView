#if canImport(UIKit)
import XCTest
@testable import RichTextView
import RichTextViewHighlighting
import RichTextViewMarkdown
import RichTextViewMath

@MainActor
final class RichConfigurationTests: XCTestCase {
    private let code = "```swift\nlet n = 42\n```"
    private let font = UIFont.monospacedSystemFont(ofSize: 19, weight: .medium)

    private func makeView(_ configuration: RichTextView.Configuration = .standard) -> RichTextView {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 360, height: 180), configuration: configuration)
        view.laysOutAsynchronously = false
        return view
    }

    private func block(in view: RichTextView) throws -> RichCodeBlockElement {
        try XCTUnwrap(view.currentSnapshot?.root.children.compactMap { $0 as? RichCodeBlockElement }.first)
    }

    private func firstFont(_ block: RichCodeBlockElement) -> UIFont? {
        block.attributedCode.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
    }

    func testConfigurationIsCopiedAtInitialization() throws {
        var config = RichTextView.Configuration()
        config.codeBlock.theme = .github
        config.codeBlock.font = font
        let original = makeView(config)
        config.codeBlock.font = font.withSize(25)
        let updated = makeView(config)
        original.setMarkdown(code)
        updated.setMarkdown(code)
        XCTAssertEqual(firstFont(try block(in: original)), font)
        XCTAssertEqual(firstFont(try block(in: updated)), font.withSize(25))
        updated.configuration.codeBlock.font = font.withSize(17)
        XCTAssertEqual(firstFont(try block(in: updated)), font.withSize(17))
        XCTAssertEqual(config.codeBlock.font.pointSize, 25)
        XCTAssertEqual(firstFont(try block(in: original)), font)
    }

    func testViewStylesAreIndependentAndRefreshTheDisplayedDocument() throws {
        let first = makeView(.init(codeBlock: .init(theme: .github, font: font)))
        let second = makeView()
        second.configuration.codeBlock.theme = .init(name: "github-dark")
        first.setMarkdown(code)
        second.setMarkdown(code)
        let light = try block(in: first)
        let dark = try block(in: second)
        XCTAssertNotEqual(light.backgroundColor, dark.backgroundColor)
        XCTAssertEqual(firstFont(light), font)
        XCTAssertEqual(firstFont(dark), .monospacedSystemFont(ofSize: 14, weight: .regular))

        first.configuration.codeBlock.theme = .init(name: "github-dark")
        XCTAssertEqual(try block(in: first).backgroundColor, dark.backgroundColor)
        first.configuration.codeBlock.font = font.withSize(24)
        XCTAssertEqual(firstFont(try block(in: first)), font.withSize(24))
        XCTAssertTrue(try block(in: second) === dark)

        first.configuration.codeBlock.theme = nil
        XCTAssertEqual(firstFont(try block(in: first)), font.withSize(24))
        XCTAssertEqual(try block(in: first).backgroundColor, first.configuration.codeBlock.backgroundColor)
    }

    func testOneOffStyleDoesNotChangeViewDefaults() throws {
        let view = makeView()
        let document = view.setMarkdown(code, configuration: .init(codeBlock: .init(font: font))).document
        view.configuration.codeBlock.font = font.withSize(22)
        XCTAssertEqual(firstFont(try block(in: view)), font)
        view.setContent(document)
        XCTAssertEqual(firstFont(try block(in: view)), font.withSize(22))
        view.configuration.font = font
        XCTAssertEqual(view.configuration.lineHeight, font.lineHeight)
        view.configuration.lineHeight = 32
        view.configuration.font = font.withSize(16)
        XCTAssertEqual(view.configuration.lineHeight, 32)
    }

    func testPartialEditsPreserveDefaultsAndTableBounds() {
        var style = RichTextView.Configuration()
        style.textColor = .red
        style.blockQuoteColor = .green
        XCTAssertEqual(style.commandTextColor, .red)
        XCTAssertEqual(style.dividerColor, .green)
        style.commandTextColor = .purple
        style.textColor = .blue
        XCTAssertEqual(style.commandTextColor, .purple)
        style.metrics.blockSpacing = 12
        style.tableStyle.minimumColumnWidth = 350
        style.tableStyle.maximumColumnWidth = 120
        XCTAssertEqual(style.tableStyle.maximumColumnWidth, 350)
        style.codeBlock.cornerRadius = -1
        XCTAssertEqual(style.codeBlock.cornerRadius, 0)
        XCTAssertEqual(style.metrics.blockSpacing, 12)
    }

    func testMathCanBeEnabledAndDisabledOnAnExistingView() throws {
        let view = makeView()
        view.setMarkdown("$$\nx^2\n$$")
        func containsFormula(_ element: RichElement) -> Bool {
            element is RichLatexElement || element.children.contains(where: containsFormula)
        }
        let initial = try XCTUnwrap(view.currentSnapshot)
        XCTAssertFalse(containsFormula(initial.root))
        view.configuration.math = .iosMath
        XCTAssertTrue(containsFormula(try XCTUnwrap(view.currentSnapshot).root))
        view.configuration.math = nil
        XCTAssertFalse(containsFormula(try XCTUnwrap(view.currentSnapshot).root))
    }

    func testBothStreamEntryPointsInheritViewStyleUnlessOverridden() async throws {
        let view = makeView(.init(codeBlock: .init(theme: .github, font: font)))
        let finished = expectation(description: "Default stream")
        let session = view.makeMarkdownStream { update in
            if update.isComplete { finished.fulfill() }
        }
        view.configuration.codeBlock.font = font.withSize(23)
        session.append("```swift\nlet n")
        session.finish(" = 42\n```")
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(firstFont(try block(in: view)), font)

        let paced = expectation(description: "Paced overload")
        let next = view.makeMarkdownStream(paced: false) { update in
            if update.isComplete { paced.fulfill() }
        }
        next.finish(code)
        await fulfillment(of: [paced], timeout: 5)
        XCTAssertEqual(firstFont(try block(in: view)), font.withSize(23))

        let custom = expectation(description: "Override stream")
        let options = RichMarkdownStreamOptions(configuration: .init(codeBlock: .init(font: font.withSize(15))))
        let override = view.makeMarkdownStream(options: options) { update in
            if update.isComplete { custom.fulfill() }
        }
        override.finish(code)
        await fulfillment(of: [custom], timeout: 5)
        XCTAssertEqual(firstFont(try block(in: view)), font.withSize(15))
    }
}
#endif
