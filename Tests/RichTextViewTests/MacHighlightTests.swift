#if os(macOS)
import AppKit
import RichTextView
@testable import RichTextViewHighlighting
import XCTest

final class MacHighlightTests: XCTestCase {
    private let font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)

    func testNativePaletteColorsAndFallback() throws {
        let code = "let sample = \"👩‍💻\"\nlet number = 42"
        let number = (code as NSString).range(of: "42").location
        var backgrounds: [NSColor] = []
        for theme in [RichCodeBlockStyle.Theme.github, .init(name: "github-dark"), .xcode, .monokai, .dracula] {
            let engine = RichSyntaxHighlighter(theme: theme, font: font)
            let block = try XCTUnwrap(engine.presentation(for: code, language: "swift", nodeID: "a"))
            backgrounds.append(try XCTUnwrap(block.backgroundColor))
            let text = block.attributedCode
            XCTAssertEqual(text.string, code)
            let keyword = try XCTUnwrap(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
            let root = try XCTUnwrap(text.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor)
            let literal = try XCTUnwrap(text.attribute(.foregroundColor, at: number, effectiveRange: nil) as? NSColor)
            XCTAssertNotEqual(keyword, root, theme.name)
            XCTAssertNotEqual(literal, root, theme.name)
            XCTAssertEqual(text.attribute(.font, at: 3, effectiveRange: nil) as? NSFont, font)
            if theme.name == "monokai" {
                let bold = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
                XCTAssertTrue(bold.fontDescriptor.symbolicTraits.contains(.bold))
            }
        }
        XCTAssertNotEqual(backgrounds[0], backgrounds[1])
        for name in ["unknown", "agate"] {
            let engine = RichSyntaxHighlighter(theme: .init(name: name), font: font)
            XCTAssertNil(engine.presentation(for: code, language: "swift", nodeID: "a"))
        }
    }

    func testStreamingMatchesStaticRenderingAcrossUnicodeBoundariesAndEdits() throws {
        let engine = RichSyntaxHighlighter(theme: .github, font: font)
        func verify(_ code: String, _ language: String) throws {
            let streamed = try XCTUnwrap(engine.presentation(
                for: code, language: language, nodeID: "stream", streaming: true
            ))
            let snapshot = try XCTUnwrap(engine.presentation(for: code, language: language, nodeID: "static"))
            XCTAssertTrue(streamed.attributedCode.string.utf8.elementsEqual(code.utf8))
            XCTAssertEqual(streamed.attributedCode, snapshot.attributedCode)
        }
        var code = ""
        for chunk in ["let", " a = ", "42\n", "// e", "\u{301}", " 👩", "\u{200D}💻", "\r", "\n", "let b = \"", "你好", "\""] {
            code += chunk
            try verify(code, "swiftlang")
        }
        try verify(code.precomposedStringWithCanonicalMapping, "swift")
        try verify("let a", "swift")
        try verify("let a = true", "javascript")
        try verify("return 1", "python3")
        XCTAssertNil(engine.presentation(for: code, language: "unknown-language", nodeID: "stream", streaming: true))
    }

    func testCacheNormalizesAliasesAndEvictsOldLanguage() throws {
        let engine = RichSyntaxHighlighter(theme: .xcode, font: font, maximumCachedCodeBlocks: 1)
        func render(_ language: String) throws -> NSAttributedString {
            try XCTUnwrap(engine.presentation(for: "let x = 42", language: language, nodeID: "id")).attributedCode
        }
        let swift = try render("swift")
        XCTAssertTrue(swift === (try render(" SwiftLang ")))
        XCTAssertFalse(swift === (try render("python3")))
        let rebuilt = try render("swift")
        XCTAssertFalse(swift === rebuilt)
        XCTAssertEqual(swift, rebuilt)
    }
}
#endif
