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
}
#endif
