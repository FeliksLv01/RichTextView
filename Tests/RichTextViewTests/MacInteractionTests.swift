#if os(macOS)
import AppKit
import XCTest
@testable import RichTextView

@MainActor
final class MacInteractionTests: XCTestCase {
    private final class Delegate: RichTextViewInteractionDelegate {
        var copied: RichSelection?
        var copiedCode: String?
        var events: [RichActionEvent] = []

        func richView(_ richView: RichTextView, copy selection: RichSelection) -> Bool {
            copied = selection
            return true
        }

        func richView(_ richView: RichTextView, copyCode code: String, nodeID: String) -> Bool {
            copiedCode = code
            return true
        }

        func richView(_ richView: RichTextView, didTrigger event: RichActionEvent) {
            events.append(event)
        }
    }

    private func layout(_ text: String, id: String = "document", action: RichAction? = nil,
                        code: String? = nil, width: CGFloat = 280) throws -> RichTextLayout {
        let value = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 15)])
        let core = try XCTUnwrap(RichCoreTextLayout(attributedText: value, constrainedWidth: width))
        let range = NSRange(location: 0, length: value.length)
        let segment = RichTextSegment(elementID: "body", range: range, globalRange: range, copyText: text, action: action)
        let run = RichTextRunBox(id: "body", frame: CGRect(origin: .zero, size: core.size),
                                 text: value, layout: core, segments: [segment], globalRange: range)
        return RichTextLayout(rootElementID: id, constrainedSize: CGSize(width: width, height: 500),
                              contentSize: core.size, runBoxes: [run], lines: [],
                              codeBlockTextByID: code.map { ["snippet": $0] } ?? [:])
    }

    func testComposedSelectionSurvivesReflowAndClearsOnReuse() async throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        let delegate = Delegate()
        view.interactionDelegate = delegate
        let emoji = "👨‍👩‍👦"
        let text = "A\(emoji) B"
        view.textLayout = try layout(text)
        view.isTextSelectionEnabled = true
        view.selectText(in: NSRange(location: 2, length: 1))
        let selected = try XCTUnwrap(view.currentSelection)
        XCTAssertEqual(selected.plainText, emoji)
        XCTAssertEqual(selected.semanticRange.start, RichSemanticPosition(elementID: "body", utf16Offset: 1))
        XCTAssertEqual(selected.globalRange, NSRange(location: 1, length: emoji.utf16.count))
        view.copy(nil)
        XCTAssertEqual(delegate.copied, selected)
        view.textLayout = try layout(text, width: 48)
        XCTAssertEqual(view.currentSelection, selected)
        view.textLayout = try layout(text, id: "new")
        XCTAssertNil(view.currentSelection)
        view.selectAll(nil)
        XCTAssertEqual(view.currentSelection?.plainText, text)
        view.isTextSelectionEnabled = false
        XCTAssertNil(view.currentSelection)
    }

    func testLinkAndCodeActionsUseDelegateAndHandlerPrecedence() async throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        let delegate = Delegate()
        view.interactionDelegate = delegate
        let link = RichAction(.link(try XCTUnwrap(URL(string: "https://example.org/test"))))
        view.textLayout = try layout("Link", action: link)
        let frame = try XCTUnwrap(view.textLayout?.interactiveRegions.first?.rects.first)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        var event: RichActionEvent?
        view.actionEventHandler = { _, value in event = value }
        view.handleContentTap(at: point)
        XCTAssertEqual(event?.action, link)
        XCTAssertTrue(delegate.events.isEmpty)
        view.actionEventHandler = nil
        let copy = RichAction(.copyCode(nodeID: "snippet"))
        view.textLayout = try layout("Copy", action: copy, code: "let n = 42")
        let button = try XCTUnwrap(view.textLayout?.interactiveRegions.first?.rects.first)
        view.handleContentTap(at: CGPoint(x: button.midX, y: button.midY))
        XCTAssertEqual(delegate.copiedCode, "let n = 42")
        XCTAssertEqual(delegate.events.map(\.action), [copy])
    }

    func testMouseDragCancelsClickAndDoubleClickSelectsWord() async throws {
        _ = NSApplication.shared
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        let text = "Alpha Beta"
        view.textLayout = try layout(text, action: RichAction(.mention(id: "a")))
        view.isTextSelectionEnabled = true
        let frame = try XCTUnwrap(view.textLayout?.interactiveRegions.first?.rects.first)
        var taps = 0
        view.actionEventHandler = { _, _ in taps += 1 }
        func event(_ type: NSEvent.EventType, x: CGFloat, clicks: Int = 1) throws -> NSEvent {
            let point = view.convert(CGPoint(x: x, y: frame.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, x: frame.minX + 1))
        view.mouseUp(with: try event(.leftMouseUp, x: frame.minX + 1))
        XCTAssertEqual(taps, 1)
        view.mouseDown(with: try event(.leftMouseDown, x: frame.minX + 1))
        view.mouseDragged(with: try event(.leftMouseDragged, x: frame.maxX + 5))
        view.mouseUp(with: try event(.leftMouseUp, x: frame.maxX + 5))
        XCTAssertEqual(view.currentSelection?.plainText, text)
        XCTAssertEqual(taps, 1)
        view.mouseDown(with: try event(.leftMouseDown, x: frame.minX + 8, clicks: 2))
        XCTAssertEqual(view.currentSelection?.plainText, "Alpha")
        let delegate = Delegate()
        view.interactionDelegate = delegate
        func command(_ character: String, code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
        }
        XCTAssertTrue(view.performKeyEquivalent(with: try command("a", code: 0)))
        XCTAssertTrue(view.performKeyEquivalent(with: try command("c", code: 8)))
        XCTAssertEqual(delegate.copied?.plainText, text)
        let menu = view.menu(for: try event(.rightMouseDown, x: frame.minX + 8))
        XCTAssertTrue(menu?.items.contains { $0.action == #selector(RichInteractionView.copy(_:)) } == true)
    }
}
#endif
