#if os(macOS)
import AppKit
import XCTest
@testable import RichTextView
import RichTextViewMarkdown

@MainActor
final class MacRenderingTests: XCTestCase {
    private final class Loader: RichImageLoader {
        var started: [String] = []
        var cancelled: [String] = []
        var complete: (@MainActor (NSImage?) -> Void)?

        func loadImage(for source: RichImageSource, completion: @escaping @MainActor (NSImage?) -> Void) -> RichImageLoadTask? {
            started.append(source.identifier)
            complete = completion
            return RichImageLoadTask { [weak self] in self?.cancelled.append(source.identifier) }
        }
    }

    func testInlineImageReservesSpaceAndReusingCancelsLoad() throws {
        let loader = Loader()
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 250, height: 200), imageLoader: loader)
        let inline = RichAttributedInlineImage(id: "a", source: .init(identifier: "file", image: nil, loadsRemotely: true),
                                               size: CGSize(width: 160, height: 100), font: .systemFont(ofSize: 14))
        let text = NSMutableAttributedString(string: "before\n")
        text.append(inline.attributedString)
        view.attributedText = text
        let layout = try XCTUnwrap(view.currentLayout)
        XCTAssertGreaterThan(layout.contentSize.height, 100)
        XCTAssertEqual(loader.started, ["file"])
        view.setImage(NSImage(size: CGSize(width: 12, height: 16)), for: "file")
        XCTAssertTrue(view.currentLayout === layout)
        view.prepareForReuse()
        XCTAssertEqual(loader.cancelled, ["file"])
        XCTAssertNil(view.currentLayout)
        view.text = "next"
        let next = try XCTUnwrap(view.currentLayout)
        loader.complete?(NSImage(size: CGSize(width: 20, height: 20)))
        XCTAssertTrue(view.currentLayout === next)
        XCTAssertLessThan(next.contentSize.height, 50)
    }

    func testWidthChangesReflowContentAndPreserveExternallyMeasuredLayouts() throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 340, height: 300))
        view.text = String(repeating: "message layout ", count: 8)
        let wide = try XCTUnwrap(view.currentLayout)
        view.frame.size.width = 110
        view.layoutSubtreeIfNeeded()
        let narrow = try XCTUnwrap(view.currentLayout)
        XCTAssertGreaterThan(narrow.contentSize.height, wide.contentSize.height)
        view.apply(wide)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.currentLayout === wide)
        view.prepareForReuse()
        XCTAssertNil(view.currentSnapshot)
    }

    func testTableMountsOnlyWhileVisibleAndClearsOnReuse() throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 340, height: 300))
        _ = view.setMarkdown("| A | B |\n|---|---|\n| 1 | 2 |")
        let box = try XCTUnwrap(view.currentLayout?.attachmentRunBoxes.first)
        XCTAssertTrue(view.subviews.contains { $0 is RichTableView })
        view.updateVisibleRect(CGRect(x: 0, y: box.frame.maxY + 20, width: 340, height: 100))
        XCTAssertFalse(view.subviews.contains { $0 is RichTableView })
        view.updateVisibleRect(nil)
        XCTAssertTrue(view.subviews.contains { $0 is RichTableView })
        view.prepareForReuse()
        XCTAssertTrue(view.subviews.isEmpty)
    }

    func testCoreTextLayoutReusesPreTypesetLinesAcrossThreadsAndIsolatesConcurrentUse() async throws {
        let font = NSFont.systemFont(ofSize: 15)
        let badge = RichInlineRunFactory.textBadge(
            attributedText: NSAttributedString(string: "Tag", attributes: [.font: font, .backgroundColor: NSColor.systemYellow]),
            contentInsets: .zero, outerInsets: .zero, cornerRadius: 2, baselineOffset: 0
        )
        let text = NSMutableAttributedString(attributedString: badge)
        text.append(NSAttributedString(string: " hello\nsecond line with enough words to wrap and truncate",
                                       attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        let (layout, createdIDs) = try await Task.detached {
            let layout = try XCTUnwrap(RichCoreTextLayout(
                attributedText: text, constrainedWidth: 110, maximumNumberOfLines: 2, lineBreakMode: .byTruncatingTail
            ))
            let badgeAttr = try XCTUnwrap(layout.attributedText.attribute(
                RichCoreTextAttribute.inlineTextBadge, at: 0, effectiveRange: nil
            ) as? RichInlineTextBadge)
            let ids = layout.withLines { $0.map(ObjectIdentifier.init) } + [badgeAttr.withLine(ObjectIdentifier.init)]
            return (layout, ids)
        }.value

        let badgeAttr = try XCTUnwrap(layout.attributedText.attribute(
            RichCoreTextAttribute.inlineTextBadge, at: 0, effectiveRange: nil
        ) as? RichInlineTextBadge)
        let mainIDs = layout.withLines { $0.map(ObjectIdentifier.init) } + [badgeAttr.withLine(ObjectIdentifier.init)]
        XCTAssertEqual(mainIDs, createdIDs, "Main thread draw should reuse background-typeset CTLine instances")

        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var disjoint = false
        layout.withLines { heldLines in
            badgeAttr.withLine { heldBadge in
                let held = Set(heldLines.map(ObjectIdentifier.init) + [ObjectIdentifier(heldBadge)])
                Thread.detachNewThread {
                    let other = Set(layout.withLines { $0.map(ObjectIdentifier.init) } + [badgeAttr.withLine(ObjectIdentifier.init)])
                    disjoint = held.isDisjoint(with: other)
                    done.signal()
                }
                XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
            }
        }
        XCTAssertTrue(disjoint)
    }

    func testBackgroundRenderingOnlyReusesBlocksWithKnownMatchingAppearance() async throws {
        let document = RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "Message")])
        let configuration = RichTextViewConfiguration.standard
        try await Task.detached {
            let renderer = RichContentRenderer()
            let session = RichTextLayoutEngine.IncrementalSession()
            let size = CGSize(width: 240, height: 500)
            func render(_ appearance: NSAppearance.Name) throws -> RichTextRunBox {
                let snapshot = renderer.render(document: document, constrainedWidth: size.width,
                                               configuration: configuration, resolver: nil,
                                               streaming: true, traits: appearance).snapshot
                return try XCTUnwrap(session.layout(snapshot: snapshot, constrainedTo: size, traits: appearance).textRunBoxes.first)
            }
            let first = try render(.aqua)
            XCTAssertTrue(try render(.aqua) === first)
            XCTAssertFalse(try render(.darkAqua) === first)

            func unscoped() throws -> RichTextRunBox {
                let snapshot = renderer.render(document: document, constrainedWidth: size.width,
                                               configuration: configuration, streaming: true).snapshot
                return try XCTUnwrap(session.layout(snapshot: snapshot, constrainedTo: size).textRunBoxes.first)
            }
            let next = try unscoped()
            XCTAssertEqual(next.text.string, "Message")
            XCTAssertFalse(try unscoped() === next)
        }.value
    }

    func testAsyncBitmapRenderPopulatesLayerAndReuseClearsContents() async throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 220, height: 60))
        view.text = "Async macOS rendering"
        view.layoutSubtreeIfNeeded()
        for _ in 0..<40 where view.layer?.sublayers?.first?.contents == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(view.layer?.sublayers?.first?.contents)
        view.prepareForReuse()
        XCTAssertNil(view.layer?.sublayers?.first?.contents)
    }

    func testAsyncBitmapMatchesWindowColorSpaceAndSkipsSameSpaceRerender() async throws {
        let frame = CGRect(x: 0, y: 0, width: 220, height: 60)
        let srgbWindow = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        srgbWindow.colorSpace = .sRGB
        let p3Window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        p3Window.colorSpace = .displayP3
        let sameSpaceOtherWindow = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        sameSpaceOtherWindow.colorSpace = .displayP3

        let view = RichTextView(frame: frame)
        srgbWindow.contentView = view
        view.text = "ColorSpace match"
        view.layoutSubtreeIfNeeded()

        func currentCGImage() -> CGImage? {
            guard let raw = view.layer?.sublayers?.first?.contents else { return nil }
            let obj = raw as AnyObject
            guard CFGetTypeID(obj) == CGImage.typeID else { return nil }
            return (obj as! CGImage)
        }

        for _ in 0..<50 where currentCGImage() == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let srgbImage = try XCTUnwrap(currentCGImage())
        XCTAssertEqual(srgbImage.colorSpace, NSColorSpace.sRGB.cgColorSpace)

        // 切到不同色域窗口（如内屏与外接显示器之间拖动）时自动按目标窗口色域重绘一次。
        srgbWindow.contentView = nil
        p3Window.contentView = view
        for _ in 0..<50 where currentCGImage() === srgbImage {
            try await Task.sleep(for: .milliseconds(10))
        }
        let p3Image = try XCTUnwrap(currentCGImage())
        XCTAssertEqual(p3Image.colorSpace, NSColorSpace.displayP3.cgColorSpace)

        // 同色域窗口焦点切换或移动不会重复重绘位图。
        p3Window.contentView = nil
        sameSpaceOtherWindow.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(currentCGImage() === p3Image)
    }
}
#endif
