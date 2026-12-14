import XCTest
import RichTextView
import RichTextViewMarkdown

final class RichContentTypewriterTests: XCTestCase {
    private let size = CGSize(width: 28, height: 28)

    private func document(_ source: String) -> RichContentDocument {
        RichMarkdownParser(imageSize: size).parse(source, documentID: "doc").document
    }

    func testVisibleClockIgnoresDestinationsAndFormatting() {
        let url = "https://example.org/" + String(repeating: "a", count: 4000)
        let doc = document("**甲**[乙👩🏽‍💻](\(url))![pic](\(url))丙")
        var writer = RichContentTypewriter()
        writer.receive(doc, isFinal: true)
        XCTAssertEqual(writer.availableUnitCount, 5)
        for (i, visible) in ["甲", "甲乙", "甲乙👩🏽‍💻", "甲乙👩🏽‍💻[pic]", "甲乙👩🏽‍💻[pic]丙"].enumerated() {
            let frame = writer.frame(at: 100 + Double(i) / 50)
            XCTAssertEqual(frame?.document.plainText, visible)
            XCTAssertEqual(frame?.visibleUnitCount, i + 1)
            XCTAssertEqual(writer.isComplete, i == 4)
        }
        XCTAssertNil(writer.frame(at: 110))
    }

    func testRefreshRateAndLateFramesDoNotAccumulateDrift() {
        for hz in [60, 90, 120] {
            var writer = RichContentTypewriter()
            writer.receive(document(String(repeating: "x", count: 501)), isFinal: true)
            for i in 0...(10 * hz) {
                _ = writer.frame(at: Double(i) / Double(hz))
                XCTAssertEqual(writer.visibleUnitCount, 1 + i * 50 / hz)
            }
            XCTAssertTrue(writer.isComplete)
        }
        var writer = RichContentTypewriter(maximumStep: 3)
        writer.receive(document("abcdefghij"), isFinal: true)
        XCTAssertEqual(writer.frame(at: 0)?.visibleUnitCount, 1)
        XCTAssertEqual(writer.frame(at: 0.052)?.visibleUnitCount, 3)
        XCTAssertEqual(writer.frame(at: 0.060)?.visibleUnitCount, 4)
        XCTAssertEqual(writer.frame(at: 30)?.visibleUnitCount, 7)
        XCTAssertNil(writer.frame(at: 30.001))
    }

    func testTinyPacketsDoNotResetTheClockOrRunAhead() {
        var writer = RichContentTypewriter()
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
        for tick in 0...200 {
            let next = stream.append("a")
            writer.receive(next.document, replaceFrom: next.replaceFrom, isFinal: false)
            _ = writer.frame(at: Double(tick) / 200)
            XCTAssertEqual(writer.visibleUnitCount, 1 + tick / 4)
        }
        XCTAssertEqual(writer.bufferedUnitCount, 150)
    }

    func testLiveInputDoesNotBankIdleTimeAndFinishesAfterDrain() {
        var writer = RichContentTypewriter()
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
        func push(_ chunk: String, final: Bool = false) {
            let update = stream.append(chunk, isFinal: final)
            writer.receive(update.document, replaceFrom: update.replaceFrom, isFinal: final)
        }
        push("[a](https://exam")
        XCTAssertEqual(writer.frame(at: 0)?.document.plainText, "a")
        XCTAssertNil(writer.frame(at: 4))
        push("ple.org)")
        XCTAssertTrue(writer.frame(at: 5)?.document.root.containsNode(ofType: .link) == true)
        push("bcdef", final: true)
        XCTAssertEqual(writer.frame(at: 30)?.document.plainText, "ab")
        XCTAssertFalse(writer.isComplete)
        XCTAssertEqual(writer.frame(at: 30.08)?.document.plainText, "abcdef")
        XCTAssertTrue(writer.isComplete)
    }

    func testPacketPlaybackMatchesRecordedPacingThroughCodeAndTables() {
        let url = "https://example.org/" + String(repeating: "x", count: 300)
        let source = """
        ## Heading

        [Read this document](\(url)) ![pic](\(url)) and **continue**.

        ```swift
        let example = 1
        ```

        | A | B |
        |---|---|
        | foo | bar |

        End.
        """
        let original = document(source)
        var stream = RichMarkdownStream(documentID: "doc", imageSize: size)
        var writer = RichContentTypewriter()
        var input = source[...]
        let total = RichContentDocumentRevealProjector().unitCount(in: original)
        for step in 1...total {
            while !input.isEmpty && writer.bufferedUnitCount < 8 {
                let chunk = input.prefix(12)
                input = input[chunk.endIndex...]
                let update = stream.append(String(chunk), isFinal: input.isEmpty)
                writer.receive(update.document, replaceFrom: update.replaceFrom, isFinal: input.isEmpty)
            }
            let frame = writer.frame(at: Double(step) / 50)
            XCTAssertEqual(frame?.visibleUnitCount, step)
            if step == total { XCTAssertEqual(frame?.document.plainText, original.plainText) }
        }
        XCTAssertTrue(writer.isComplete)
    }

    func testPartialCodeAndMathReplay() throws {
        var writer = RichContentTypewriter()
        writer.receive(document("```swift\nabc\n```"), isFinal: true)
        let partial = try XCTUnwrap(writer.frame(at: 0)?.document.root.children.first)
        XCTAssertEqual(partial.plainText, "a")
        XCTAssertEqual(partial.content(as: RichCodeBlockContent.self)?.isStreaming, true)
        let full = try XCTUnwrap(writer.frame(at: 0.1)?.document.root.children.first)
        XCTAssertEqual(full.content(as: RichCodeBlockContent.self)?.isStreaming, false)
        let formula = document("$$abc$$")
        var replay = RichContentTypewriter(revealsMathSource: true)
        replay.receive(formula, isFinal: true)
        XCTAssertEqual(replay.frame(at: 1)?.document.root.children.first?.content(as: RichMathContent.self)?.latex, "a")
        XCTAssertEqual(replay.frame(at: 1.04)?.document.plainText, formula.plainText)
    }
}
