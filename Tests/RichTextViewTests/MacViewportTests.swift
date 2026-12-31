#if os(macOS)
import AppKit
import os
import XCTest
@testable import RichTextView

@MainActor
final class MacViewportTests: XCTestCase {
    private func tiles(_ view: RichTextView) -> [CALayer] {
        view.layer?.sublayers?.first?.sublayers?.filter { $0.contents != nil } ?? []
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<200 {
            if ready() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for a display transaction")
    }

    func testFinishedPreloadCanBindDuringTheSameMainThreadTurn() throws {
        let frame = CGRect(x: 0, y: 0, width: 320, height: 60)
        let view = RichTextView(frame: frame)
        view.text = "Scrolling"
        let layout = try XCTUnwrap(view.textLayout)
        view.prepareForReuse()
        let bitmap = try XCTUnwrap(RichTextPreload(layout: layout, size: frame.size, in: view))
        // A FIFO marker waits for the renderer without servicing main-queue callbacks.
        let finished = DispatchSemaphore(value: 0)
        RichDisplayWorker.shared.async(priority: .prefetch) { finished.signal() }
        XCTAssertEqual(finished.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(bitmap.isReady)
        view.apply(layout, preload: bitmap)
        XCTAssertNotNil(view.layer?.sublayers?.first?.contents)
    }

    func testInvalidatingPreloadedPixelsPreservesLayoutAndSelection() async throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 60))
        let alternatePalette = OSAllocatedUnfairLock(initialState: false)
        view.textColor = NSColor(name: nil) { _ in alternatePalette.withLock { $0 } ? .red : .blue }
        view.text = "A selected message"
        let layout = try XCTUnwrap(view.textLayout)
        view.prepareForReuse()
        let preload = try XCTUnwrap(RichTextPreload(layout: layout, size: view.bounds.size, in: view))
        try await waitUntil { preload.isReady }
        view.apply(layout, preload: preload)
        let content = try XCTUnwrap(view.layer?.sublayers?.first)
        let original = try XCTUnwrap(content.contents as AnyObject?) as! CGImage
        view.isTextSelectionEnabled = true
        view.selectText(in: NSRange(location: 0, length: 1))
        let selection = try XCTUnwrap(view.currentSelection)
        alternatePalette.withLock { $0 = true }
        view.invalidateDrawing()
        try await waitUntil { content.contents != nil && content.contents as AnyObject? !== original }
        let repainted = try XCTUnwrap(content.contents as AnyObject?) as! CGImage
        XCTAssertNotEqual(try XCTUnwrap(original.dataProvider?.data) as Data, try XCTUnwrap(repainted.dataProvider?.data) as Data)
        XCTAssertTrue(view.textLayout === layout)
        XCTAssertEqual(view.currentSelection, selection)
    }

    func testQueuedPreloadPromotesOnceAndIgnoresReusedView() async throws {
        let frame = CGRect(x: 0, y: 0, width: 320, height: 60)
        let first = RichTextView(frame: frame)
        let second = RichTextView(frame: frame)
        first.text = "A message entering the viewport"
        let layout = try XCTUnwrap(first.textLayout)
        first.prepareForReuse()

        let gate = DispatchSemaphore(value: 0)
        RichDisplayWorker.shared.async { _ = gate.wait(timeout: .now() + 4) }
        defer { gate.signal() }
        let bitmap = try XCTUnwrap(RichTextPreload(layout: layout, size: frame.size, in: first))
        XCTAssertFalse(bitmap.isReady)
        first.apply(layout, preload: bitmap)
        first.prepareForReuse()
        second.apply(layout, preload: bitmap)
        try await waitUntil { bitmap.isReady && second.layer?.sublayers?.first?.contents != nil }
        XCTAssertNil(first.layer?.sublayers?.first?.contents)

        let image = try XCTUnwrap(second.layer?.sublayers?.first?.contents as AnyObject?)
        gate.signal()
        let drained = expectation(description: "Original prefetch has drained")
        RichDisplayWorker.shared.async(priority: .prefetch) { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 2)
        first.apply(layout, preload: bitmap)
        XCTAssertTrue(first.layer?.sublayers?.first?.contents as AnyObject? === image)
    }

    func testPreloadDisplaysImmediatelyOnlyForMatchingContentAndEnvironment() async throws {
        let frame = CGRect(x: 0, y: 0, width: 320, height: 60)
        let view = RichTextView(frame: frame)
        view.appearance = NSAppearance(named: .aqua)
        view.text = "A short message"
        let layout = try XCTUnwrap(view.textLayout)
        let bitmap = try XCTUnwrap(RichTextPreload(layout: layout, size: frame.size, in: view))
        try await waitUntil { bitmap.isReady }
        view.prepareForReuse()
        view.apply(layout, preload: bitmap)
        let original = try XCTUnwrap(view.layer?.sublayers?.first?.contents as AnyObject?)
        view.prepareForReuse()
        view.apply(layout, preload: bitmap)
        XCTAssertTrue(view.layer?.sublayers?.first?.contents as AnyObject? === original)

        view.prepareForReuse()
        view.text = "A changed message"
        let edited = try XCTUnwrap(view.textLayout)
        view.prepareForReuse()
        view.apply(edited, preload: bitmap)
        XCTAssertNil(view.layer?.sublayers?.first?.contents)
        try await waitUntil { view.layer?.sublayers?.first?.contents != nil }
        XCTAssertFalse(view.layer?.sublayers?.first?.contents as AnyObject? === original)

        view.prepareForReuse()
        view.setFrameSize(CGSize(width: 280, height: 60))
        view.apply(layout, preload: bitmap)
        XCTAssertNil(view.layer?.sublayers?.first?.contents)
        view.prepareForReuse()
        view.frame = frame
        view.appearance = NSAppearance(named: .darkAqua)
        view.apply(layout, preload: bitmap)
        XCTAssertNil(view.layer?.sublayers?.first?.contents)
        XCTAssertNil(RichTextPreload(layout: layout, size: CGSize(width: 320, height: 6000), in: view))
    }

    func testScrollViewTracksLongDocumentWithoutExplicitViewport() async throws {
        let frame = CGRect(x: 0, y: 0, width: 360, height: 350)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: frame)
        window.contentView = scroll
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 360, height: 20_000))
        scroll.documentView = view
        view.text = String(repeating: "Text with a long scroll range\n", count: 1300)
        scroll.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.wantsUpdateLayer)
        try await waitUntil { self.tiles(view).contains { $0.frame.contains(CGPoint(x: 5, y: 5)) } }
        let top = try XCTUnwrap(tiles(view).first { $0.frame.minY == 0 })
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 200))
        scroll.contentView.scroll(to: .zero)
        XCTAssertTrue(tiles(view).contains { $0 === top })
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 15_000))
        try await waitUntil { self.tiles(view).contains { $0.frame.contains(CGPoint(x: 5, y: 15_100)) } }
        XCTAssertFalse(tiles(view).contains { $0 === top })
        XCTAssertLessThan(tiles(view).reduce(0) { $0 + $1.frame.height }, frame.height * 8)
        view.updateVisibleRect(.null)
        XCTAssertTrue(tiles(view).isEmpty)
        view.updateVisibleRect(nil)
        try await waitUntil { !self.tiles(view).isEmpty }
        window.contentView = nil
        XCTAssertTrue(tiles(view).isEmpty)
    }

    func testLateInlineImagePreservesUnrelatedTiles() async throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 360, height: 5000))
        view.updateVisibleRect(CGRect(x: 0, y: 0, width: 360, height: 1000))
        let inline = RichAttributedInlineImage(id: "id", source: .init(identifier: "file", image: nil, loadsRemotely: true),
                                               size: CGSize(width: 40, height: 40), font: .systemFont(ofSize: 14))
        let text = NSMutableAttributedString(attributedString: inline.attributedString)
        text.append(NSAttributedString(string: String(repeating: "Follow-up text\n", count: 300)))
        view.attributedText = text
        func pixels(at y: CGFloat) -> AnyObject? {
            tiles(view).first { $0.frame.contains(CGPoint(x: 10, y: y)) }?.contents as AnyObject?
        }
        try await waitUntil { pixels(at: 10) != nil && pixels(at: 800) != nil }
        let old = try XCTUnwrap(pixels(at: 10))
        let other = try XCTUnwrap(pixels(at: 800))
        let gate = DispatchSemaphore(value: 0)
        RichDisplayWorker.shared.async { _ = gate.wait(timeout: .now() + 3) }
        view.setImage(NSImage(size: CGSize(width: 40, height: 40), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }, for: "file")
        // Move the changed image out of prefetch but keep it inside the retention margin.
        view.updateVisibleRect(CGRect(x: 0, y: 800, width: 360, height: 512))
        view.updateVisibleRect(CGRect(x: 0, y: 0, width: 360, height: 1000))
        gate.signal()
        try await waitUntil { pixels(at: 10) != nil && pixels(at: 10) !== old }
        XCTAssertTrue(pixels(at: 800) === other)
    }

    func testJumpAndReuseWhileWorkerIsBlockedDoesNotInstallOldTiles() async throws {
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Worker started")
        RichDisplayWorker.shared.async {
            started.fulfill()
            _ = gate.wait(timeout: .now() + 4)
        }
        defer { gate.signal() }
        await fulfillment(of: [started], timeout: 2)
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 3500, height: 5000))
        view.updateVisibleRect(CGRect(x: 0, y: 0, width: 400, height: 400))
        view.text = "Document"
        view.updateVisibleRect(CGRect(x: 3000, y: 4200, width: 300, height: 400))
        view.updateVisibleRect(.null)
        view.prepareForReuse()
        view.frame.size = CGSize(width: 300, height: 60)
        view.text = "Next"
        gate.signal()
        try await waitUntil { view.layer?.sublayers?.first?.contents != nil }
        XCTAssertTrue(tiles(view).isEmpty)
        view.displaysAsynchronously = false
        XCTAssertFalse(view.wantsUpdateLayer)
        XCTAssertNil(view.layer?.sublayers?.first?.contents)
        view.displaysAsynchronously = true
        try await waitUntil { view.layer?.sublayers?.first?.contents != nil }
    }
}
#endif
