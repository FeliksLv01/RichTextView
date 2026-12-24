#if canImport(UIKit)
import XCTest
import UIKit
@testable import RichTextView

@MainActor
final class RichTextViewUsageTests: XCTestCase {
    func testAsyncSubmissionsCoalesceAndTrackReturningWidth() async throws {
        let engine = RichTextLayoutEngine()
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 100), layoutEngine: engine)
        view.laysOutAsynchronously = false
        view.setContent(RichContentDocument(id: "old", children: [.paragraph(id: "old-p", text: "old")]))
        engine.removeAllCachedLayouts()
        view.laysOutAsynchronously = true
        view.bounds.size.width = 180
        for index in 0..<20 {
            view.setContent(RichContentDocument(id: "doc-\(index)", children: [.paragraph(id: "p", text: "value \(index)")]))
        }
        view.bounds.size.width = 320
        view.layoutSubviews()
        for _ in 0..<100 where view.currentLayout?.rootElementID != "doc-19" {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(view.currentLayout?.rootElementID, "doc-19")
        XCTAssertEqual(view.currentLayout?.constrainedSize.width, 320)
        XCTAssertEqual(engine.cachedLayoutCount, 1)
    }

    func testApplyingLayoutReplacesSimpleSourceAcrossWidthChanges() throws {
        let view = makeView()
        view.text = "old"
        let other = makeView()
        other.text = "new"
        let layout = try XCTUnwrap(other.currentLayout)
        view.apply(layout)
        view.bounds.size.width += 50
        view.layoutSubviews()
        XCTAssertNil(view.text)
        XCTAssertTrue(view.currentLayout === layout)
        XCTAssertTrue(view.currentSnapshot?.root === other.currentSnapshot?.root)
        XCTAssertEqual(view.sizeThatFits(view.bounds.size), layout.contentSize)
    }

    func testStringEntryPointProducesLayout() {
        let view = makeView()

        view.text = "Plain text"

        XCTAssertEqual(view.text, "Plain text")
        XCTAssertNotNil(view.currentSnapshot)
        XCTAssertGreaterThan(view.currentLayout?.contentSize.height ?? 0, 0)
    }

    func testNativeLinkAttributesHitURLAndString() throws {
        let view = makeView()
        let url = try XCTUnwrap(URL(string: "https://example.com/docs"))
        let text = NSMutableAttributedString(string: "URL / String")
        let ranges = [NSRange(location: 0, length: 3), NSRange(location: 6, length: 6)]
        text.addAttribute(.link, value: url, range: ranges[0])
        text.addAttribute(.link, value: url.absoluteString, range: ranges[1])
        text.addAttribute(.foregroundColor, value: UIColor.red, range: NSRange(location: 7, length: 2))
        view.attributedText = text

        let regions = try XCTUnwrap(view.currentLayout?.interactiveRegions)
        XCTAssertEqual(regions.map(\.range), ranges)
        var events: [RichActionEvent] = []
        view.actionEventHandler = { _, event in events.append(event) }
        for region in regions {
            let rect = try XCTUnwrap(region.rects.first)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            XCTAssertEqual(view.action(at: point), RichAction(.link(url)))
            XCTAssertEqual(view.actionIdentifier(at: point), "link:\(url.absoluteString)")
            view.handleContentTap(at: point)
        }
        let outside = CGPoint(x: -1, y: try XCTUnwrap(regions.first?.rects.first).midY)
        XCTAssertNil(view.action(at: outside))
        view.handleContentTap(at: outside)
        XCTAssertEqual(events.map(\.range), ranges)
        XCTAssertEqual(events.map(\.action), Array(repeating: RichAction(.link(url)), count: 2))
    }

    func testTruncatedMiddleDoesNotExposeInvisibleLinks() throws {
        let view = makeView()
        view.frame.size.width = 110
        view.numberOfLines = 1
        view.lineBreakMode = .byTruncatingMiddle
        let source = "First " + String(repeating: "padding ", count: 20) + "hidden " + String(repeating: "padding ", count: 20) + "last"
        let labels = ["First", "hidden", "last"]
        view.setText(source, actions: labels.map { (RichAction(.custom($0)), (source as NSString).range(of: $0)) })
        let regions = try XCTUnwrap(view.currentLayout?.interactiveRegions)
        XCTAssertEqual(regions.map(\.action), [RichAction(.custom("First")), RichAction(.custom("last"))])
        for region in regions {
            let rect = try XCTUnwrap(region.rects.first)
            XCTAssertEqual(view.action(at: CGPoint(x: rect.midX, y: rect.midY)), region.action)
        }
    }

    func testBatchActionsPreserveTextIdentityGeometryAndPayload() throws {
        let view = makeView()
        let source = "👋 hello world"
        let hello = (source as NSString).range(of: "hello")
        let world = (source as NSString).range(of: "world")
        let first = RichAction(.custom("open", payload: ["id": "1"]))
        let second = RichAction(.custom("open", payload: ["id": "2"]))
        view.text = source
        let original = try XCTUnwrap(view.currentLayout?.textRunBoxes.first)
        view.setText(source, actions: [(second, world), (first, hello)])
        let layout = try XCTUnwrap(view.currentLayout)
        let run = try XCTUnwrap(layout.textRunBoxes.first)
        XCTAssertEqual(view.currentSnapshot?.root.children.count, 1)
        XCTAssertEqual(run.segments.map(\.elementID), original.segments.map(\.elementID))
        XCTAssertTrue(run.layout === original.layout)
        XCTAssertEqual(layout.interactiveRegions.map(\.action), [first, second])
        XCTAssertEqual(layout.interactiveRegions.map(\.range), [hello, world])

        var events: [RichActionEvent] = []
        view.actionEventHandler = { _, event in events.append(event) }
        for range in [hello, world] {
            let rects = run.layout.selectionRects(for: range)
            let rect = try XCTUnwrap(rects.first)
            view.handleContentTap(at: CGPoint(x: rect.midX, y: rect.midY))
            let event = try XCTUnwrap(events.last)
            XCTAssertEqual(event.elementID, run.segments.first?.elementID)
            XCTAssertEqual(event.range, range)
            XCTAssertEqual(event.rects, rects)
            XCTAssertEqual(event.trigger, .tap)
        }
        XCTAssertEqual(events.map(\.action), [first, second])
        view.setText(source, actions: [(second, hello), (first, world)])
        XCTAssertFalse(run.text.isEqual(to: try XCTUnwrap(view.currentLayout?.textRunBoxes.first?.text)))
        XCTAssertEqual(view.currentLayout?.interactiveRegions.map(\.action), [second, first])
    }

    func testLegacyIdentifiersRoundTripAndCustomPayloadHasValueEquality() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/a:b"))
        let examples: [(RichAction.Kind, String)] = [
            (.link(url), "link:https://example.com/a:b"), (.mention(id: "x:y"), "mention:x:y"),
            (.copyCode(nodeID: "1"), "copy-code:1"), (.codeBlock(nodeID: "2"), "code-block:2"),
            (.custom("custom:foo"), "custom:foo")
        ]
        for (kind, identifier) in examples {
            XCTAssertEqual(RichAction(kind).legacyIdentifier, identifier)
            XCTAssertEqual(RichAction(legacyIdentifier: identifier)?.kind, kind)
        }
        XCTAssertNil(RichAction(legacyIdentifier: ""))
        func attributed(_ id: String) -> NSAttributedString {
            NSAttributedString(string: "Open", attributes: [.richAction: RichAction(.custom("open", payload: ["id": id]))])
        }
        XCTAssertTrue(attributed("1").isEqual(to: attributed("1")))
        XCTAssertFalse(attributed("1").isEqual(to: attributed("2")))
    }

    func testBlockImageAndMentionBadgeProduceTypedRegions() throws {
        let view = makeView()
        let action = RichAction(.custom("preview", payload: ["name": "image"]))
        let image = RichImageElement(id: "photo", source: RichImageSource(identifier: "photo", image: nil),
                                     size: CGSize(width: 16, height: 16), font: view.font, action: action, display: .block)
        let badge = RichTextBadgeElement(id: "badge", attributedText: NSAttributedString(string: "@user"),
                                         contentInsets: .zero, cornerRadius: 0, actionIdentifier: "mention:user")
        view.apply(RichElementSnapshot(root: RichContainerElement(id: "root", children: [image, badge])))
        let regions = try XCTUnwrap(view.currentLayout?.interactiveRegions)
        XCTAssertEqual(regions.map(\.elementID), ["photo", "badge"])
        XCTAssertEqual(regions.map(\.action), [action, RichAction(.mention(id: "user"))])
        XCTAssertEqual(regions.map(\.range), [NSRange(location: 0, length: 1), NSRange(location: 2, length: 1)])
        for region in regions {
            let rect = try XCTUnwrap(region.rects.first)
            XCTAssertEqual(view.action(at: CGPoint(x: rect.midX, y: rect.midY)), region.action)
        }
    }

    func testLegacyActionConfigurationAndDelegateForwarding() throws {
        final class Delegate: RichTextViewInteractionDelegate {
            var identifiers: [String] = []
            func richView(_ richView: RichTextView, didActivate actionIdentifier: String) {
                identifiers.append(actionIdentifier)
            }
        }
        let view = makeView()
        let delegate = Delegate()
        view.interactionDelegate = delegate
        view.text = "Link Mention"
        let identifiers = ["link:https://example.com", "mention:abc"]
        view.setTextActions([(identifiers[0], NSRange(location: 0, length: 4))])
        view.setTextAction(identifiers[1], range: NSRange(location: 5, length: 7))
        for region in try XCTUnwrap(view.currentLayout?.interactiveRegions) {
            let rect = try XCTUnwrap(region.rects.first)
            view.handleContentTap(at: CGPoint(x: rect.midX, y: rect.midY))
        }
        XCTAssertEqual(delegate.identifiers, identifiers)
        view.removeAllTextActions()
        XCTAssertEqual(view.currentLayout?.interactiveRegions, [])
    }

    func testNodeActionOverridesLinkAcrossRendererReuse() throws {
        let view = makeView()
        let content = RichLinkContent(href: "https://example.com", title: "Docs", icon: "")
        var events: [RichAction] = []
        view.actionEventHandler = { _, event in events.append(event.action) }
        for id in ["one", "two"] {
            let action = RichAction(.custom("preview", payload: ["id": id]))
            let node = RichContentNode(id: "link", type: .link, content: content, action: action)
            view.setContent(RichContentDocument(id: "doc", children: [node]))
            let region = try XCTUnwrap(view.currentLayout?.interactiveRegions.first)
            let rect = try XCTUnwrap(region.rects.first)
            view.handleContentTap(at: CGPoint(x: rect.midX, y: rect.midY))
            XCTAssertEqual(events.last, action)
        }
        XCTAssertEqual(events.count, 2)
    }

    func testAccessibilityLinksUseUnionFrameAndActivateTheirOwnRegion() throws {
        let view = makeView()
        view.frame.size.width = 85
        let text = "hello a long link spanning multiple lines"
        let action = RichAction(.mention(id: "person"))
        let range = (text as NSString).range(of: "a long link spanning multiple lines")
        view.setAttributedText(NSAttributedString(string: text), actions: [(action, range)])
        let region = try XCTUnwrap(view.currentLayout?.interactiveRegions.first)
        let links = view.accessibilityElements?.compactMap { $0 as? UIAccessibilityElement }.filter {
            $0.accessibilityTraits.contains(.link)
        }
        XCTAssertEqual(links?.count, 1)
        let link = try XCTUnwrap(links?.first)
        XCTAssertGreaterThan(region.rects.count, 1)
        XCTAssertEqual(link.accessibilityLabel, (text as NSString).substring(with: range))
        XCTAssertEqual(link.accessibilityFrameInContainerSpace, region.rects.reduce(.null) { $0.union($1) })
        var event: RichActionEvent?
        view.actionEventHandler = { _, value in event = value }
        XCTAssertTrue(link.accessibilityActivate())
        XCTAssertEqual(event?.trigger, .accessibility)
        XCTAssertEqual(event?.action, action)
        XCTAssertEqual(event?.elementID, region.elementID)
        XCTAssertEqual(event?.range, range)
        XCTAssertEqual(event?.rects, region.rects)
    }

    func testTableUsesHostLoaderAndInjectedEngine() throws {
        final class Loader: RichImageLoader {
            var requests = 0
            var complete: (@MainActor (UIImage?) -> Void)?
            func loadImage(for source: RichImageSource, completion: @escaping @MainActor (UIImage?) -> Void) -> RichImageLoadTask? {
                requests += 1
                complete = completion
                return RichImageLoadTask {}
            }
        }
        let loader = Loader()
        let engine = RichTextLayoutEngine()
        let host = RichTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100), layoutEngine: engine, imageLoader: loader)
        host.laysOutAsynchronously = false
        let image = RichImageElement(id: "photo", source: RichImageSource(identifier: "remote", image: nil, loadsRemotely: true),
                                     size: CGSize(width: 16, height: 16), font: .systemFont(ofSize: 14))
        let cell = RichTableCellElement(id: "cell", alignment: .natural, children: [image])
        let row = RichTableRowElement(id: "row", cells: [cell])
        let table = RichTableElement(id: "table", rows: [(row, false)], style: .standard)
        host.apply(RichElementSnapshot(root: RichContainerElement(id: "root", children: [table])))
        let canvas = try XCTUnwrap(host.subviews.compactMap { ($0 as? RichTableView)?.canvas }.first)
        XCTAssertEqual(loader.requests, 1)
        XCTAssertEqual(engine.cachedLayoutCount, 1)
        let loaded = try XCTUnwrap(UIImage(systemName: "photo"))
        let obsolete = try XCTUnwrap(loader.complete)
        let layout = try XCTUnwrap(host.currentLayout)
        host.prepareForReuse()
        host.apply(layout)
        let replacement = try XCTUnwrap(host.subviews.compactMap { ($0 as? RichTableView)?.canvas }.first)
        obsolete(loaded)
        XCTAssertTrue(replacement.loadedImages.isEmpty)
        loader.complete?(loaded)
        XCTAssertTrue(replacement.loadedImages["remote"] === loaded)
        XCTAssertTrue(canvas.loadedImages.isEmpty)
    }

    func testTableCellForwardsActionInHostCoordinates() throws {
        let host = makeView()
        let action = RichAction(.custom("docs", payload: ["id": "v2"]))
        let link = RichContentNode(id: "link", type: .link, content: RichLinkContent(
            href: "https://example.com", title: "Documentation", icon: ""
        ), action: action)
        let cell = RichContentNode(id: "cell", type: .tableCell, content: RichTableCellContent(alignment: .right), children: [link])
        let leading = (0..<6).map { RichContentNode(id: "spacer-\($0)", type: .tableCell) }
        let row = RichContentNode(id: "row", type: .tableRow, children: leading + [cell])
        host.setContent(RichContentDocument(id: "doc", children: [
            .paragraph(id: "intro", text: "Introduction"),
            RichContentNode(id: "table", type: .table, children: [row])
        ]))
        host.layoutIfNeeded()
        let table = try XCTUnwrap(host.subviews.compactMap { $0 as? RichTableView }.first)
        let canvas = try XCTUnwrap(table.canvas)
        let provider = try XCTUnwrap(host.currentLayout?.attachmentRunBoxes.first?.element.provider as? RichTableViewProvider)
        let cellLayout = try XCTUnwrap(provider.model.rows.first?.last)
        let scroll = try XCTUnwrap(canvas.superview as? UIScrollView)
        scroll.contentOffset.x = scroll.contentSize.width - scroll.bounds.width
        XCTAssertGreaterThan(scroll.contentOffset.x, 0)
        let region = try XCTUnwrap(cellLayout.layout.interactiveRegions.first)
        let rect = try XCTUnwrap(region.rects.first)
        var event: RichActionEvent?
        host.actionEventHandler = { sender, value in
            XCTAssertTrue(sender === host)
            event = value
        }
        canvas.handleTap(at: CGPoint(x: cellLayout.frame.minX + rect.midX, y: cellLayout.frame.minY + rect.midY))
        XCTAssertEqual(event?.trigger, .tap)
        XCTAssertEqual(event?.action, action)
        XCTAssertEqual(event?.elementID, link.id)
        XCTAssertEqual(event?.range, region.range)
        XCTAssertNotEqual(event?.rects, region.rects)
        XCTAssertEqual(event?.rects, region.rects.map { canvas.convert($0.offsetBy(dx: cellLayout.frame.minX, dy: cellLayout.frame.minY), to: host) })
        let linkElement = try XCTUnwrap((canvas.accessibilityElements as? [UIAccessibilityElement])?.first { $0.accessibilityTraits.contains(.link) })
        XCTAssertTrue(linkElement.accessibilityActivate())
        XCTAssertEqual(event?.trigger, .accessibility)
    }

    func testTableCopyUsesCellCodeLayout() throws {
        let host = makeView()
        host.codeCopyPasteboard = .withUniqueName()
        defer { UIPasteboard.remove(withName: host.codeCopyPasteboard.name) }
        let code = RichContentNode(id: "snippet", type: .codeBlock, content: RichCodeBlockContent(language: "swift"),
            children: [RichContentNode(id: "source", type: .text, content: RichTextContent(text: "let sample = 42"))])
        let cell = RichContentNode(id: "cell", type: .tableCell, children: [code])
        let row = RichContentNode(id: "row", type: .tableRow, children: [cell])
        host.setContent(RichContentDocument(id: "doc", children: [RichContentNode(id: "table", type: .table, children: [row])]))
        let table = try XCTUnwrap(host.subviews.compactMap { $0 as? RichTableView }.first)
        let canvas = try XCTUnwrap(table.canvas)
        let provider = try XCTUnwrap(host.currentLayout?.attachmentRunBoxes.first?.element.provider as? RichTableViewProvider)
        let source = try XCTUnwrap(provider.model.rows.first?.first)
        let copy = try XCTUnwrap(source.layout.interactiveRegions.first { $0.action.kind == .copyCode(nodeID: "snippet") }?.rects.first)
        canvas.handleTap(at: CGPoint(x: source.frame.minX + copy.midX, y: source.frame.minY + copy.midY))
        XCTAssertEqual(host.codeCopyPasteboard.string, "let sample = 42")
    }

    func testTableCanvasTilesEachAxisAndDrawsFarCells() throws {
        let table = RichTableView()
        for (rowCount, columnCount, tiled) in [(2, 16, false), (2, 17, true), (30, 2, true)] {
            let rows = (0..<rowCount).map { row in
                RichTableRowElement(id: "r\(row)", cells: (0..<columnCount).map { column in
                    let id = "\(row)-\(column)"
                    return RichTableCellElement(id: id, alignment: .left, children: [
                        RichTextElement(id: "text-\(id)", attributedText: NSAttributedString(string: "X"))
                    ])
                })
            }
            let model = try XCTUnwrap(RichTableLayoutBuilder.make(id: "table", rows: rows.map { ($0, false) },
                constrainedWidth: 240, style: RichTableStyle(minimumColumnWidth: 64, maximumColumnWidth: 64)))
            table.apply(model)
            let canvas = try XCTUnwrap(table.canvas)
            XCTAssertEqual(canvas.frame, CGRect(origin: .zero, size: model.contentSize))
            XCTAssertTrue(canvas.subviews.isEmpty)
            XCTAssertEqual(canvas.gestureRecognizers?.count, 1)
            XCTAssertTrue(canvas.gestureRecognizers?.first is UITapGestureRecognizer)
            XCTAssertEqual(canvas.layer is CATiledLayer, tiled)
            XCTAssertEqual(canvas.layer.contentsScale, UIScreen.main.scale, accuracy: 0.01)
            if let tile = canvas.layer as? CATiledLayer {
                XCTAssertEqual(tile.tileSize, CGSize(width: 512, height: 512))
                XCTAssertEqual(type(of: tile).fadeDuration(), 0)
            }
            // Clip to the interior of the last cell so neither a grid line nor a header can produce ink.
            let frame = try XCTUnwrap(model.rows.last?.last?.frame)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(size: frame.size, format: format).image { renderer in
                renderer.cgContext.translateBy(x: -frame.minX, y: -frame.minY)
                canvas.layer.draw(in: renderer.cgContext)
            }
            let bytes = try XCTUnwrap(image.cgImage?.dataProvider?.data) as Data
            XCTAssertTrue(bytes.contains { $0 != 0 })
        }
    }

    private func mountTable(in host: RichTextView) throws -> RichTableView {
        let cell = RichContentNode(id: "cell", type: .tableCell, children: [.paragraph(id: "p", text: "Reusable")])
        let row = RichContentNode(id: "row", type: .tableRow, children: [cell])
        let doc = RichContentDocument(id: "doc", children: [RichContentNode(id: "table", type: .table, children: [row])])
        host.setContent(doc)
        return try XCTUnwrap(host.subviews.compactMap { $0 as? RichTableView }.first)
    }

    func testTableReuseAcrossHostsInSameViewController() throws {
        let owner = UIViewController()
        let first = makeView()
        let second = makeView()
        owner.view.addSubview(first)
        owner.view.addSubview(second)
        let original = try mountTable(in: first)
        first.prepareForReuse()
        XCTAssertNil(original.canvas)
        XCTAssertTrue(try mountTable(in: second) === original)
        XCTAssertNotNil(original.canvas)
    }

    func testTablePoolsFollowNearestViewControllerWhenHostMoves() throws {
        let parent = UIViewController()
        let child = UIViewController()
        parent.addChild(child)
        parent.view.addSubview(child.view)
        child.didMove(toParent: parent)
        let host = makeView()
        parent.view.addSubview(host)
        let original = try mountTable(in: host)
        host.prepareForReuse()
        let childHost = makeView()
        child.view.addSubview(childHost)
        let childTable = try mountTable(in: childHost)
        XCTAssertFalse(childTable === original)
        childHost.prepareForReuse()
        child.view.addSubview(host)
        XCTAssertTrue(try mountTable(in: host) === childTable)
        host.prepareForReuse()
        parent.view.addSubview(host)
        XCTAssertTrue(try mountTable(in: host) === original)
    }

    func testReleasingViewControllerReleasesIdleTable() throws {
        let host = makeView()
        weak var page: UIViewController?
        weak var idleTable: RichTableView?
        try autoreleasepool {
            let owner = UIViewController()
            page = owner
            owner.view.addSubview(host)
            idleTable = try mountTable(in: host)
            host.prepareForReuse()
            XCTAssertNotNil(idleTable)
        }
        XCTAssertNil(page)
        XCTAssertNil(idleTable)
    }

    func testMemoryWarningClearsIdleTablesOnAllPages() throws {
        let firstPage = UIViewController()
        let secondPage = UIViewController()
        let first = makeView()
        let second = makeView()
        firstPage.view.addSubview(first)
        secondPage.view.addSubview(second)
        weak var firstTable: RichTableView?
        weak var secondTable: RichTableView?
        try autoreleasepool {
            firstTable = try mountTable(in: first)
            secondTable = try mountTable(in: second)
            first.prepareForReuse()
            second.prepareForReuse()
        }
        XCTAssertNotNil(firstTable)
        XCTAssertNotNil(secondTable)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertNil(firstTable)
        XCTAssertNil(secondTable)
        withExtendedLifetime((firstPage, secondPage)) {}
    }

    func testStreamingReusesUnchangedTilesAndInvalidatesAppearance() throws {
        let view = makeView()
        let layer = try XCTUnwrap(view.layer as? RichRenderLayer)
        let engine = RichTextLayoutEngine()
        func update(_ tail: String) {
            let document = RichContentDocument(id: "stream", children: [
                .paragraph(id: "fixed", text: String(repeating: "Stable paragraph. ", count: 150)),
                .paragraph(id: "tail", text: tail)
            ])
            let snapshot = RichContentRenderer().render(document: document, constrainedWidth: 320, configuration: .standard).snapshot
            let layout = engine.layout(snapshot: snapshot, constrainedTo: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
            view.frame.size = CGSize(width: 320, height: max(1_025, layout.contentSize.height))
            view.apply(snapshot, layout: layout)
            layer.display()
        }
        update("First")
        let tiles = try XCTUnwrap(layer.sublayers?.first as? CATiledLayer)
        let old = DisplaySummary(view.newRenderDisplayTask())
        update("First plus more streamed text")
        XCTAssertTrue(layer.sublayers?.first === tiles)
        let next = view.newRenderDisplayTask()
        let summary = try XCTUnwrap(DisplaySummary(next))
        XCTAssertEqual(summary.unchangedPrefixHeight(comparedTo: old), next.layout?.textRunBoxes.last?.frame.minY)
        next.traits = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(DisplaySummary(next)?.unchangedPrefixHeight(comparedTo: old), 0)
        view.prepareForReuse()
        XCTAssertNil(tiles.superlayer)
    }

    func testStreamingFadeOnlyIncludesAppendedTextAndRejectsRewrites() throws {
        let view = makeView()
        view.text = "Hello"
        let old = view.newRenderDisplayTask()
        view.text = "Hello world"
        let next = view.newRenderDisplayTask()
        old.animatesStreamingChanges = true
        next.animatesStreamingChanges = true
        let summary = try XCTUnwrap(DisplaySummary(next))
        let rects = try XCTUnwrap(summary.appendedTextRects(in: XCTUnwrap(next.layout), comparedTo: DisplaySummary(old)))
        XCTAssertEqual(rects.count, 1)
        let run = try XCTUnwrap(next.layout?.textRunBoxes.first)
        let prefix = try XCTUnwrap(run.layout.selectionRects(for: NSRange(location: 0, length: 5)).first)
        XCTAssertTrue(rects.allSatisfy { $0.minX >= prefix.maxX })
        view.text = "Rewritten answer"
        let rewritten = view.newRenderDisplayTask()
        rewritten.animatesStreamingChanges = true
        XCTAssertNil(DisplaySummary(rewritten)?.appendedTextRects(in: try XCTUnwrap(rewritten.layout), comparedTo: summary))
    }

    func testShortSynchronousLayerDrawsIntoNativeBackingStore() {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 32, height: 24)
        let observer = NativeLayerDelegate()
        layer.delegate = observer
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        var drew = false
        delegate.task.display = { context, size, _ in
            drew = true
            XCTAssertEqual(size, layer.bounds.size)
            context.setFillColor(UIColor.red.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
        }
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        XCTAssertTrue(drew)
        XCTAssertTrue(observer.willDraw)
        XCTAssertNotNil(layer.contents)
    }

    func testAsyncBitmapReplacesContentsOnlyAfterDrawing() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        let view = makeView()
        window.addSubview(view)
        view.text = "Old"
        view.layer.display()
        let old = try XCTUnwrap(view.layer.contents as AnyObject?)
        view.animatesStreamingChanges = true
        let installed = expectation(description: "New bitmap installed")
        view.didDisplay = { installed.fulfill() }
        view.text = "New"
        view.layer.displayIfNeeded()
        XCTAssertTrue(view.layer.contents as AnyObject? === old)
        await fulfillment(of: [installed], timeout: 2)
        XCTAssertNotNil(view.layer.contents)
        XCTAssertFalse(view.layer.contents as AnyObject? === old)
    }

    func testAsyncBitmapKeepsOldGenerationUntilReadyAndDiscardCancelledWork() async throws {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 100, height: 250)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        delegate.task.display = { context, size, _ in context.fill(CGRect(origin: .zero, size: size)) }
        layer.display()
        let old = try XCTUnwrap(layer.contents as AnyObject?)
        let started = expectation(description: "Background drawing starts")
        let finished = expectation(description: "Cancelled drawing finishes")
        delegate.task = RichRenderLayerDisplayTask()
        delegate.task.requiresAtomicBitmap = true
        delegate.task.display = { _, _, cancelled in
            if !cancelled() {
                started.fulfill()
                let deadline = CACurrentMediaTime() + 3
                while !cancelled() && CACurrentMediaTime() < deadline { Thread.sleep(forTimeInterval: 0.001) }
                finished.fulfill()
            }
        }
        layer.setNeedsDisplay()
        layer.display()
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(layer.contents as AnyObject? === old)
        layer.clearDisplayContents()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertNil(layer.contents, "A reused view must reject stale rendering results")
    }

    func testHorizontalCodeTracksInnerAndOuterScrolling() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let document = UIScrollView(frame: window.bounds)
        document.contentSize = CGSize(width: 320, height: 12000)
        window.addSubview(document)
        let code = RichCodeBlockView(frame: CGRect(x: 0, y: 0, width: 320, height: 5000))
        document.addSubview(code)
        let source = String(repeating: String(repeating: "a", count: 400) + "\n", count: 260)
        code.apply(attributedCode: NSAttributedString(string: source, attributes: [.font: UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)]),
                   language: "Swift", backgroundColor: .clear, contentInsets: .zero, cornerRadius: 0)
        code.layoutIfNeeded()
        let scroll = try XCTUnwrap(code.subviews.compactMap { $0 as? UIScrollView }.first)
        let text = try XCTUnwrap(scroll.subviews.compactMap { $0 as? RichTextView }.first)
        XCTAssertGreaterThan(scroll.contentSize.width, 2048)
        text.layer.displayIfNeeded()
        func waitForTile(x: CGFloat, y: CGFloat) async {
            let ready = expectation(for: NSPredicate { _, _ in
                text.layer.sublayers?.contains { $0.frame.origin == CGPoint(x: x, y: y) && $0.contents != nil } == true
            }, evaluatedWith: nil)
            await fulfillment(of: [ready], timeout: 3)
        }
        await waitForTile(x: 0, y: 0)
        scroll.contentOffset.x = 1536
        await waitForTile(x: 1536, y: 0)
        document.contentOffset.y = 2080
        await waitForTile(x: 1536, y: 2048)
        XCTAssertFalse(text.layer.sublayers?.contains { $0.frame.minY == 0 } == true)
        document.contentOffset.y = 6400
        XCTAssertFalse(text.layer.sublayers?.contains { $0.contents != nil } == true, "Offscreen code releases all tiles")
        document.contentOffset.y = 2080
        await waitForTile(x: 1536, y: 2048)

        // Moving the code block vertically without scrolling updates its viewport.
        code.frame.origin.y = 2080
        await waitForTile(x: 1536, y: 0)

        // Detaching from the window immediately drops viewport tiles without reverting to CATiledLayer.
        code.removeFromSuperview()
        XCTAssertFalse(text.layer.sublayers?.contains { $0.contents != nil || $0 is CATiledLayer } == true)
        document.addSubview(code)
        await waitForTile(x: 1536, y: 0)

        code.prepareForReuse()
        XCTAssertEqual(scroll.contentOffset, .zero)
        XCTAssertEqual(text.frame, .zero)
        XCTAssertNil(text.currentLayout)
    }

    func testOffscreenViewportRedrawClearsStaleBackingAndNotifiesDisplay() {
        let layer = RichRenderLayer()
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        delegate.task.display = { context, size, _ in
            context.fill(CGRect(origin: .zero, size: size))
        }

        // Start with a non-tiled bitmap, then grow past the tiling threshold while offscreen.
        layer.bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        layer.display()
        XCTAssertNotNil(layer.contents)

        var notified = 0
        delegate.task.didDisplay = { notified += 1 }
        layer.updateVisibleRect(.null)
        layer.bounds = CGRect(x: 0, y: 0, width: 200, height: 2048)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        XCTAssertNil(layer.contents)
        XCTAssertEqual(notified, 1)

        // Switch to CATiledLayer, then mark offscreen again and ensure CATiledLayer is detached.
        layer.updateVisibleRect(nil)
        layer.displayIfNeeded()
        XCTAssertTrue(layer.sublayers?.contains { $0 is CATiledLayer } == true)
        layer.updateVisibleRect(.null)
        layer.displayIfNeeded()
        XCTAssertFalse(layer.sublayers?.contains { $0 is CATiledLayer } == true)
    }

    func testStreamingViewportPreservesUnchangedPrefixTiles() async throws {
        let view = makeView()
        let layer = try XCTUnwrap(view.layer as? RichRenderLayer)
        let engine = RichTextLayoutEngine()
        func applyTail(_ tail: String) {
            let document = RichContentDocument(id: "stream", children: [
                .paragraph(id: "fixed", text: String(repeating: "Stable prefix paragraph line. ", count: 180)),
                .paragraph(id: "tail", text: tail)
            ])
            let snapshot = RichContentRenderer().render(
                document: document, constrainedWidth: 320, configuration: .standard
            ).snapshot
            let layout = engine.layout(
                snapshot: snapshot,
                constrainedTo: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
            )
            view.frame.size = CGSize(width: 320, height: max(1536, layout.contentSize.height))
            view.apply(snapshot, layout: layout)
            let tailMinY = layout.textRunBoxes.last?.frame.minY ?? 1024
            view.updateVisibleRect(CGRect(x: 0, y: max(0, tailMinY - 300), width: 320, height: 600))
            layer.displayIfNeeded()
        }

        applyTail("Initial tail")
        let readyFirst = expectation(for: NSPredicate { _, _ in
            let tiles = layer.sublayers ?? []
            return !tiles.isEmpty && tiles.allSatisfy { $0.contents != nil }
        }, evaluatedWith: nil)
        await fulfillment(of: [readyFirst], timeout: 3)

        let tailOriginY = try XCTUnwrap(view.currentLayout?.textRunBoxes.last?.frame.minY)
        XCTAssertGreaterThan(tailOriginY, 512)
        let cleanTileY = floor(tailOriginY / 512 - 1) * 512
        let dirtyTileY = floor(tailOriginY / 512) * 512
        let cleanBefore = try XCTUnwrap(layer.sublayers?.first { $0.frame.minY == cleanTileY }?.contents as AnyObject?)
        let dirtyBefore = try XCTUnwrap(layer.sublayers?.first { $0.frame.minY == dirtyTileY }?.contents as AnyObject?)

        applyTail("Initial tail with appended streaming tokens")
        let updatedTail = expectation(for: NSPredicate { _, _ in
            guard let current = layer.sublayers?.first(where: { $0.frame.minY == dirtyTileY })?.contents else {
                return false
            }
            return current as AnyObject !== dirtyBefore
        }, evaluatedWith: nil)
        await fulfillment(of: [updatedTail], timeout: 3)

        let cleanAfter = try XCTUnwrap(layer.sublayers?.first { $0.frame.minY == cleanTileY }?.contents as AnyObject?)
        XCTAssertTrue(cleanAfter === cleanBefore, "Unchanged prefix viewport tile must not be redrawn")
    }

    func testDisplayWorkerPinsSingleRenderThreadForCoreTextReuse() async throws {
        let layout = try XCTUnwrap(RichCoreTextLayout(
            attributedText: NSAttributedString(
                string: "Pinned display worker thread line\nSecond line",
                attributes: [.font: UIFont.systemFont(ofSize: 15)]
            ),
            constrainedWidth: 200
        ))
        func sampleWorkerLines() async -> [ObjectIdentifier] {
            await withCheckedContinuation { continuation in
                RichDisplayWorker.shared.async {
                    continuation.resume(returning: layout.linesForCurrentThread().map(ObjectIdentifier.init))
                }
            }
        }
        let first = await sampleWorkerLines()
        await Task.yield()
        let second = await sampleWorkerLines()
        XCTAssertEqual(first, second)
    }

    func testDisplayWorkerVisibleJobsPreemptQueuedPrefetchAndDemoteStaleVisible() async {
        let gate = DispatchSemaphore(value: 0)
        let startedBlocker = expectation(description: "Worker occupied by initial job")
        let completedAll = expectation(description: "All scheduled jobs finished")
        completedAll.expectedFulfillmentCount = 4
        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            var stillVisible = true
            func append(_ item: String) { lock.withLock { items.append(item) } }
            func snapshot() -> [String] { lock.withLock { items } }
        }
        let recorder = Recorder()

        RichDisplayWorker.shared.async(priority: .visible) {
            startedBlocker.fulfill()
            _ = gate.wait(timeout: .now() + 3)
        }
        await fulfillment(of: [startedBlocker], timeout: 2)

        RichDisplayWorker.shared.async(priority: .prefetch) {
            recorder.append("prefetch-1")
            completedAll.fulfill()
        }
        RichDisplayWorker.shared.async(priority: .visible, isStillVisible: { recorder.stillVisible }) {
            recorder.append("stale-visible-demoted")
            completedAll.fulfill()
        }
        recorder.stillVisible = false
        RichDisplayWorker.shared.async(priority: .visible, isStillVisible: { true }) {
            recorder.append("current-visible")
            completedAll.fulfill()
        }
        RichDisplayWorker.shared.async(priority: .prefetch) {
            recorder.append("prefetch-2")
            completedAll.fulfill()
        }
        gate.signal()
        await fulfillment(of: [completedAll], timeout: 3)
        XCTAssertEqual(
            recorder.snapshot(),
            ["current-visible", "prefetch-1", "prefetch-2", "stale-visible-demoted"]
        )
    }

    func testMediumStaticLayerRendersAsynchronouslyOffMainThread() async {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 360, height: 600)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        let rendered = expectation(description: "Medium static bitmap installed asynchronously")
        var drewOnBackground = false
        delegate.task.display = { context, size, _ in
            drewOnBackground = !Thread.isMainThread
            context.fill(CGRect(origin: .zero, size: size))
        }
        delegate.task.didDisplay = { rendered.fulfill() }
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        XCTAssertNil(layer.contents, "Medium static view should not block main thread synchronously")
        await fulfillment(of: [rendered], timeout: 2)
        XCTAssertTrue(drewOnBackground)
        XCTAssertNotNil(layer.contents)
    }

    func testCodeBlockAvoidsRoundedContainerOffscreenClipping() throws {
        let code = RichCodeBlockView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        code.apply(
            attributedCode: NSAttributedString(string: "let x = 1"),
            language: "swift",
            backgroundColor: .secondarySystemBackground,
            contentInsets: .zero,
            cornerRadius: 10
        )
        code.layoutIfNeeded()
        XCTAssertFalse(code.clipsToBounds)
        let scroll = try XCTUnwrap(code.subviews.compactMap { $0 as? UIScrollView }.first)
        XCTAssertTrue(scroll.clipsToBounds)
        XCTAssertEqual(scroll.layer.cornerRadius, 0)
    }

    func testViewportBoundsBothAxesAndTranslatesClips() async {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 3200, height: 2176)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        let viewport = CGRect(x: 3072, y: 2048, width: 128, height: 128)
        let visible = expectation(description: "Bottom-right tile draws first in document coordinates")
        var first = true
        delegate.task.display = { context, size, _ in
            let clip = context.boundingBoxOfClipPath
            if first {
                first = false
                XCTAssertEqual(CGRect(x: clip.minX, y: size.height - clip.maxY, width: clip.width, height: clip.height), viewport)
                visible.fulfill()
            }
            context.fill(clip)
        }
        layer.updateVisibleRect(viewport)
        layer.displayIfNeeded()
        let ready = expectation(for: NSPredicate { _, _ in
            let tiles = layer.sublayers ?? []
            return tiles.count == 4 && tiles.allSatisfy {
                $0.contents != nil && $0.frame.width <= 512 && $0.frame.height <= 512
            } && tiles.contains { $0.frame == viewport }
        }, evaluatedWith: nil)
        await fulfillment(of: [visible, ready], timeout: 3)
    }

    func testHorizontalOnlyViewportEvictsDistantColumnsAndReusesOverlap() async throws {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 48_000, height: 100)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        delegate.task.display = { context, _, _ in context.fill(context.boundingBoxOfClipPath) }
        func move(_ x: CGFloat, expecting columns: Set<CGFloat>) async {
            layer.updateVisibleRect(CGRect(x: x, y: 0, width: 512, height: 100))
            layer.displayIfNeeded()
            let ready = expectation(for: NSPredicate { _, _ in
                let tiles = layer.sublayers ?? []
                return Set(tiles.map { $0.frame.minX }) == columns && tiles.allSatisfy { $0.contents != nil }
            }, evaluatedWith: nil)
            await fulfillment(of: [ready], timeout: 3)
        }
        await move(0, expecting: [0, 512])
        let first = try XCTUnwrap(layer.sublayers?.first { $0.frame.minX == 512 }?.contents)
        await move(512, expecting: [0, 512, 1024])
        XCTAssertTrue(layer.sublayers?.first { $0.frame.minX == 512 }?.contents as AnyObject? === first as AnyObject)
        await move(4096, expecting: [3584, 4096, 4608])
        layer.updateVisibleRect(nil)
        layer.displayIfNeeded()
        XCTAssertTrue(layer.sublayers?.contains { $0 is CATiledLayer } == true)
    }

    func testAsyncViewportPrioritizesVisibleStripsAndCancelsObsoleteWork() async {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 80, height: 12_288)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        let first = CGRect(x: 0, y: 2_048, width: 80, height: 512)
        let second = first.offsetBy(dx: 0, dy: 6_144)
        var drawn: [CGFloat] = [] // Accessed only on the serial display queue.
        delegate.task.display = { context, size, cancelled in
            guard !Thread.isMainThread else { return XCTFail("Strip drew on the main thread") }
            let y = size.height - context.boundingBoxOfClipPath.maxY
            drawn.append(y)
            if drawn.count == 1 {
                XCTAssertEqual(y, first.minY)
                DispatchQueue.main.sync {
                    XCTAssertNil(layer.sublayers?.first?.contents)
                    layer.updateVisibleRect(second)
                    layer.updateVisibleRect(second.offsetBy(dx: 0, dy: 1))
                }
                XCTAssertTrue(cancelled())
            } else if drawn.count == 2 {
                XCTAssertEqual(y, second.minY)
            } else {
                XCTAssertTrue([second.minY - 512, second.maxY].contains(y), "Skipped old prefetch requests")
            }
            context.fill(context.boundingBoxOfClipPath)
        }

        layer.updateVisibleRect(first)
        layer.displayIfNeeded()
        let expected = Set([second.minY - 512, second.minY, second.maxY])
        let installed = expectation(for: NSPredicate { _, _ in
            let strips = layer.sublayers ?? []
            return strips.count == expected.count && strips.allSatisfy { $0.contents != nil }
                && Set(strips.map { $0.frame.minY }) == expected
        }, evaluatedWith: nil)
        await fulfillment(of: [installed], timeout: 3)
    }

    func testViewportPrefetchAndRetentionChangeIndependently() async throws {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 80, height: 4096)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        delegate.task.display = { context, _, _ in context.fill(context.boundingBoxOfClipPath) }

        func waitForStrips(_ ready: () -> Bool) async throws {
            for _ in 0..<200 {
                if ready() { return }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTFail("Timed out waiting for viewport strips")
        }

        func move(to y: CGFloat, expecting origins: Set<CGFloat>) async throws {
            layer.updateVisibleRect(CGRect(x: 0, y: y, width: 80, height: 512))
            layer.displayIfNeeded()
            try await waitForStrips {
                let strips = layer.sublayers ?? []
                return Set(strips.map { $0.frame.minY }) == origins && strips.allSatisfy { $0.contents != nil }
            }
        }

        try await move(to: 250, expecting: [0, 512])
        let original = try XCTUnwrap(layer.sublayers?.first { $0.frame.minY == 512 }?.contents)
        // Cross a prefetch boundary without changing the retention range.
        try await move(to: 260, expecting: [0, 512, 1024])
        try await move(to: 1020, expecting: [0, 512, 1024, 1536])
        // Only the retention range changes here.
        try await move(to: 1030, expecting: [512, 1024, 1536])
        XCTAssertTrue(layer.sublayers?.first { $0.frame.minY == 512 }?.contents as AnyObject? === original as AnyObject)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        try await waitForStrips {
            guard let bitmap = layer.sublayers?.first(where: { $0.frame.minY == 512 })?.contents else { return false }
            return bitmap as AnyObject !== original as AnyObject
        }
    }

    func testReturningToViewportWhileCancelledStripIsStillDrawing() async {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 80, height: 8_192)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        let rect = CGRect(x: 0, y: 0, width: 80, height: 512)
        let installed = expectation(description: "Replacement strip installed")
        var firstDraw = true
        delegate.task.display = { context, _, cancelled in
            if firstDraw {
                firstDraw = false
                guard !Thread.isMainThread else { return XCTFail("Strip drew on the main thread") }
                DispatchQueue.main.sync {
                    layer.updateVisibleRect(rect.offsetBy(dx: 0, dy: 4_096))
                    layer.updateVisibleRect(rect)
                }
                XCTAssertTrue(cancelled())
            } else {
                XCTAssertFalse(cancelled())
                context.fill(context.boundingBoxOfClipPath)
            }
        }
        delegate.task.didDisplay = {
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(layer.sublayers?.first?.frame.minY, 0)
            XCTAssertNotNil(layer.sublayers?.first?.contents)
            installed.fulfill()
        }
        layer.updateVisibleRect(rect)
        layer.displayIfNeeded()
        await fulfillment(of: [installed], timeout: 2)
    }

    func testTiledDrawingUsesSystemClipAndDoesNotRetainDisplayTask() throws {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 120, height: 10_000)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        let clip = CGRect(x: 10, y: 480, width: 50, height: 20)
        var visible: CGRect?
        delegate.task.display = { context, size, _ in
            let rect = context.boundingBoxOfClipPath
            visible = CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
        }
        layer.display()
        XCTAssertNil(visible)
        let tiles = try XCTUnwrap(layer.sublayers?.first as? CATiledLayer)
        XCTAssertEqual(tiles.tileSize, CGSize(width: 512, height: 512))
        XCTAssertEqual(type(of: tiles).fadeDuration(), 0)
        _ = UIGraphicsImageRenderer(size: clip.size).image { renderer in
            renderer.cgContext.translateBy(x: -clip.minX, y: -clip.minY)
            tiles.draw(in: renderer.cgContext)
        }
        XCTAssertEqual(visible, clip)

        weak var task: RichRenderLayerDisplayTask?
        task = delegate.task
        delegate.task = RichRenderLayerDisplayTask()
        XCTAssertNil(task)
    }

    func testTilingThresholdUsesBothDimensions() throws {
        let view = makeView()
        view.text = "Threshold"
        let layer = try XCTUnwrap(view.layer as? RichRenderLayer)
        for size in [CGSize(width: 1_025, height: 100), CGSize(width: 100, height: 1_025), CGSize(width: 1_024, height: 100)] {
            layer.bounds.size = size
            layer.display()
            XCTAssertEqual(layer.sublayers?.contains { $0 is CATiledLayer } ?? false, size.width > 1_024 || size.height > 1_024)
        }
        XCTAssertNotNil(layer.contents)
    }

    func testSwitchingContentReleasesDocumentElements() {
        let view = makeView()
        let snapshot = RichElementSnapshot(root: RichContainerElement(id: "replacement", children: []))
        let layout = RichTextLayoutEngine().layout(snapshot: snapshot, constrainedTo: view.bounds.size)
        let replacements: [() -> Void] = [
            { view.text = "Plain" },
            { view.attributedText = NSAttributedString(string: "Attributed") },
            { view.apply(snapshot) },
            { view.apply(snapshot, layout: layout) },
            { view.apply(layout) },
            { view.prepareForReuse() }
        ]
        for replace in replacements {
            weak var child: RichElement?
            autoreleasepool {
                view.setContent(RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "Prior")]))
                child = view.currentSnapshot?.root.children.first
                XCTAssertNotNil(child)
                replace()
            }
            XCTAssertNil(child)
        }
    }

    func testReuseReleasesTiledLayoutAndPixels() {
        let view = makeView()
        view.bounds.size.height = 4_000
        weak var layout: RichTextLayout?
        autoreleasepool {
            view.text = "Tile"
            view.layer.display()
            layout = view.currentLayout
            XCTAssertNotNil(layout)
            view.prepareForReuse()
            view.layer.display()
        }
        XCTAssertNil(layout)
        XCTAssertNil(view.layer.contents)
        XCTAssertFalse(view.layer.sublayers?.contains { $0 is CATiledLayer } ?? false)
    }

    func testDisplayedBitmapAndSummaryReleaseLayout() async throws {
        let layer = RichRenderLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 200, height: 50)
        let delegate = StreamingLayerDelegate()
        layer.richDisplayDelegate = delegate
        weak var previousLayout: RichTextLayout?
        let done = expectation(description: "Async streaming frame installed")
        autoreleasepool {
            let view = makeView()
            view.text = "Completed frame"
            delegate.task = view.newRenderDisplayTask()
            delegate.task.animatesStreamingChanges = true
            delegate.task.didDisplay = { done.fulfill() }
            previousLayout = delegate.task.layout
            layer.display()
            delegate.task = RichRenderLayerDisplayTask()
        }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertNotNil(layer.contents)
        XCTAssertNil(previousLayout)
    }

    func testOffscreenMemoryWarningDiscardsAndRestoresBitmap() {
        let view = makeView()
        view.text = "Restore me"
        view.layer.display()
        XCTAssertNotNil(view.layer.contents)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        view.layer.display()
        XCTAssertNil(view.layer.contents)
        let window = UIWindow(frame: view.bounds)
        window.addSubview(view)
        view.layer.display()
        XCTAssertNotNil(view.layer.contents)
    }

    func testReuseAfterOffscreenMemoryWarningResumesDisplay() {
        let view = makeView()
        view.text = "First cell"
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        view.prepareForReuse()
        view.text = "Reused offscreen"
        view.layer.display()
        XCTAssertNotNil(view.layer.contents)
    }

    func testAttributedStringEntryPointPreservesContentAndProducesLayout() {
        let source = NSAttributedString(
            string: "Attributed text",
            attributes: [.font: UIFont.boldSystemFont(ofSize: 18)]
        )
        let view = makeView()

        view.attributedText = source

        XCTAssertEqual(view.attributedText?.string, source.string)
        XCTAssertNotNil(view.currentSnapshot)
        XCTAssertGreaterThan(view.currentLayout?.contentSize.height ?? 0, 0)
    }

    func testDocumentEntryPointRendersThroughUnifiedNodeTree() {
        let document = RichContentDocument(
            id: "root",
            children: [.paragraph(id: "paragraph", text: "Node tree")]
        )
        let view = makeView()

        view.setContent(document)

        XCTAssertEqual(view.currentSnapshot?.root.id, "root")
        XCTAssertGreaterThan(view.currentLayout?.contentSize.height ?? 0, 0)
    }

    func testDocumentEntryPointDefersRenderingUntilWidthIsAvailable() {
        let view = RichTextView()
        view.laysOutAsynchronously = false

        view.setContent(RichContentDocument(
            id: "root",
            children: [.paragraph(id: "paragraph", text: "Deferred node tree")]
        ))

        XCTAssertNil(view.currentSnapshot)

        view.frame.size = CGSize(width: 240, height: 1_000)
        view.layoutIfNeeded()

        XCTAssertEqual(view.currentSnapshot?.root.id, "root")
        XCTAssertEqual(view.currentLayout?.constrainedSize.width, 240)
    }

    func testDocumentSupportsInlineImageBetweenTextNodes() throws {
        let document = RichContentDocument(
            root: RichContentNode(
                id: "root",
                type: .root,
                children: [
                    RichContentNode(
                        id: "paragraph",
                        type: .paragraph,
                        children: [
                            RichContentNode(id: "before", type: .text, content: RichTextContent(text: "Before ")),
                            RichContentNode(
                                id: "image",
                                type: .image,
                                content: RichImageContent(
                                    source: "example://image",
                                    title: "Image",
                                    size: CGSize(width: 24, height: 20)
                                )
                            ),
                            RichContentNode(id: "after", type: .text, content: RichTextContent(text: " after"))
                        ]
                    )
                ]
            )
        )
        let result = RichContentRenderer().render(
            document: document,
            constrainedWidth: 320,
            configuration: .standard,
            resolver: TestImageResolver()
        )
        let paragraph = try XCTUnwrap(result.snapshot.root.children.first as? RichContainerElement)

        XCTAssertEqual(paragraph.children.count, 3)
        let image = try XCTUnwrap(paragraph.children.dropFirst().first as? RichImageElement)
        XCTAssertEqual(image.size, CGSize(width: 24, height: 20))
        XCTAssertTrue(result.unhandledNodeTypes.isEmpty)
    }

    func testImageNodeCanBeInsertedAfterAsyncSizeResolution() async throws {
        let view = makeView()
        let initialDocument = RichContentDocument(
            id: "async-image-document",
            children: [.paragraph(
                id: "paragraph",
                children: [
                    .text(id: "before", "Before "),
                    .text(id: "after", "after")
                ]
            )]
        )
        view.setContent(initialDocument, resolver: TestImageResolver())

        XCTAssertFalse(containsImage(in: try XCTUnwrap(view.currentSnapshot?.root)))

        let updatedDocument = await Task.detached {
            RichContentDocument(
                id: "async-image-document",
                children: [.paragraph(
                    id: "paragraph",
                    children: [
                        .text(id: "before", "Before "),
                        RichContentNode(
                            id: "loaded-image",
                            type: .image,
                            content: RichImageContent(
                                source: "example://loaded-image",
                                title: "Loaded image",
                                size: CGSize(width: 80, height: 45)
                            )
                        ),
                        .text(id: "after", "after")
                    ]
                )]
            )
        }.value
        view.setContent(updatedDocument, resolver: TestImageResolver())

        let root = try XCTUnwrap(view.currentSnapshot?.root)
        let image = try XCTUnwrap(flatten(root).compactMap { $0 as? RichImageElement }.first)
        XCTAssertEqual(image.id, "loaded-image")
        XCTAssertEqual(image.size, CGSize(width: 80, height: 45))
    }

    func testTextNodeSupportsSemanticForegroundAndBackgroundColors() throws {
        let document = RichContentDocument(
            root: RichContentNode(
                id: "root",
                type: .root,
                children: [RichContentNode(
                    id: "text",
                    type: .text,
                    content: RichTextContent(
                        text: "Styled",
                        style: RichTextStyle(
                            foregroundColor: "systemOrange",
                            backgroundColor: "secondarySystemFill"
                        )
                    )
                )]
            )
        )
        let result = RichContentRenderer().render(
            document: document,
            constrainedWidth: 320,
            configuration: .standard
        )
        let text = try XCTUnwrap(result.snapshot.root.children.first as? RichTextElement)

        XCTAssertEqual(
            text.attributedText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
            UIColor.systemOrange
        )
        XCTAssertEqual(
            text.attributedText.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? UIColor,
            UIColor.secondarySystemFill
        )
    }

    func testCustomNodeTypeCanBeRegisteredWithoutChangingTheLibrary() throws {
        let nodeType = RichContentNodeType(rawValue: "test-answer-card")
        let document = RichContentDocument(root: RichContentNode(
            id: "root",
            type: .root,
            children: [RichContentNode(id: "card", type: nodeType)]
        ))
        let registry = RichContentElementBuilderRegistry.standard.registering(
            TestCustomNodeBuilder(nodeType: nodeType)
        )
        let rendered = RichContentRenderer(registry: registry).render(
            document: document,
            constrainedWidth: 320,
            configuration: .standard
        )
        let element = try XCTUnwrap(rendered.snapshot.root.children.first as? RichTextElement)

        XCTAssertEqual(element.attributedText.string, "Custom answer card")
        XCTAssertTrue(rendered.unhandledNodeTypes.isEmpty)
    }

    private func makeView() -> RichTextView {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 1_000))
        view.laysOutAsynchronously = false
        return view
    }

    private func containsImage(in element: RichElement) -> Bool {
        flatten(element).contains { $0 is RichImageElement }
    }

    private func flatten(_ element: RichElement) -> [RichElement] {
        [element] + element.children.flatMap(flatten)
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

    private final class TestCustomNodeBuilder: RichContentElementBuilding {
        let inputs = false
        let nodeType: RichContentNodeType

        init(nodeType: RichContentNodeType) {
            self.nodeType = nodeType
        }

        func build(
            node: RichContentNode,
            children: [RichElement],
            context: RichContentRenderContext
        ) -> RichElement? {
            RichTextElement(
                id: node.id,
                attributedText: NSAttributedString(string: "Custom answer card"),
                display: .block
            )
        }
    }
}

private final class NativeLayerDelegate: NSObject, CALayerDelegate {
    var willDraw = false

    func layerWillDraw(_ layer: CALayer) {
        willDraw = true
    }
}

@MainActor
private final class StreamingLayerDelegate: RichRenderLayerDelegate {
    var task = RichRenderLayerDisplayTask()
    func newRenderDisplayTask(forTiling: Bool) -> RichRenderLayerDisplayTask { task }
}

@MainActor
final class RichSelectionTests: XCTestCase {
    func testStateTransitionsKeepTheOppositeEndpointFixed() {
        let first = RichSemanticPosition(elementID: "p", utf16Offset: 1)
        let middle = RichSemanticPosition(elementID: "p", utf16Offset: 3)
        let last = RichSemanticPosition(elementID: "p", utf16Offset: 5)
        let initial = RichSemanticRange(start: first, end: middle)
        let extended = RichSemanticRange(start: first, end: last)
        var state = RichSelectionState.idle
        state.beginDrag(.start)
        XCTAssertEqual(state, .idle)
        state = .longPressing(anchor: initial, current: initial)
        state.extend(to: extended)
        XCTAssertEqual(state, .longPressing(anchor: initial, current: extended))
        state.finish()
        XCTAssertEqual(state, .selected(extended))
        state.beginDrag(.end)
        state.extend(to: initial)
        XCTAssertEqual(state, .dragging(handle: .end, anchor: first, current: initial))
        state.finish()
        state.beginDrag(.start)
        XCTAssertEqual(state, .dragging(handle: .start, anchor: middle, current: initial))
    }

    func testStreamingRebasesLongPressAndHandleAnchors() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let view = RichTextView(frame: window.bounds)
        window.addSubview(view)
        view.initialSelectionPolicy = .paragraph

        func update(prefix: String, includeAnchor: Bool = true) {
            var blocks = [("prefix", prefix)]
            if includeAnchor { blocks.append(("anchor", "Alpha")) }
            blocks.append(("tail", "Bravo"))
            let children = blocks.map { id, text in
                RichTextElement(id: id, attributedText: NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 20)]),
                                display: .block)
            }
            let snapshot = RichElementSnapshot(root: RichContainerElement(id: "stream", children: children, spacing: 12))
            view.apply(snapshot, layout: RichTextLayoutEngine.shared.layout(snapshot: snapshot, constrainedTo: view.bounds.size))
        }
        func box(_ id: String) throws -> RichTextRunBox {
            try XCTUnwrap(view.currentLayout?.textRunBoxes.first { $0.segments.first?.elementID == id })
        }
        func point(_ id: String, atEnd: Bool = false) throws -> CGPoint {
            let frame = try box(id).frame
            return CGPoint(x: atEnd ? frame.maxX : frame.midX, y: frame.midY)
        }

        update(prefix: "1")
        let controller = try enableSelection(in: view)
        controller.beginLongPress(at: try point("anchor"))
        let initial = try XCTUnwrap(view.currentSelection?.semanticRange)
        XCTAssertEqual(initial.start.elementID, "anchor")
        controller.extendSelection(to: try point("tail", atEnd: true))
        let extended = try XCTUnwrap(view.currentSelection?.semanticRange)
        XCTAssertEqual(extended.end.elementID, "tail")
        update(prefix: "A longer prefix")
        XCTAssertEqual(controller.state, .longPressing(anchor: initial, current: extended))
        XCTAssertEqual(view.currentSelection?.globalRange.location, try box("anchor").globalRange.location)
        controller.extendSelection(to: try point("anchor"))
        XCTAssertEqual(view.currentSelection?.semanticRange, initial)
        controller.finishInteraction()
        controller.beginHandleDrag(.end, at: try point("anchor", atEnd: true))
        update(prefix: "A much longer prefix, inserted while dragging")
        controller.extendSelection(to: try point("tail", atEnd: true))
        XCTAssertEqual(controller.state, .dragging(handle: .end, anchor: initial.start, current: extended))
        XCTAssertEqual(view.currentSelection?.plainText, "Alpha\nBravo")
        controller.finishInteraction()
        update(prefix: "Short again")
        XCTAssertEqual(controller.state, .selected(extended))
        XCTAssertEqual(view.currentSelection?.globalRange.location, try box("anchor").globalRange.location)
        update(prefix: "Gone", includeAnchor: false)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertNil(view.currentSelection)
    }

    func testLosingGestureAnchorClearsAnOtherwiseMappableRange() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let view = RichTextView(frame: window.bounds)
        window.addSubview(view)
        view.initialSelectionPolicy = .currentLine
        let controller = try enableSelection(in: view)
        func update(includeMiddle: Bool) {
            let ids = includeMiddle ? ["first", "middle", "tail"] : ["first", "tail"]
            let children = ids.map { id in
                RichTextElement(id: id, attributedText: NSAttributedString(string: id, attributes: [.font: UIFont.systemFont(ofSize: 20)]),
                                display: id == "tail" ? .block : .inline)
            }
            let snapshot = RichElementSnapshot(root: RichContainerElement(id: "stream", children: children))
            view.apply(snapshot, layout: RichTextLayoutEngine.shared.layout(snapshot: snapshot, constrainedTo: view.bounds.size))
        }
        for dragHandle in [false, true] {
            update(includeMiddle: true)
            let first = try XCTUnwrap(view.currentLayout?.textRunBoxes.first)
            let last = try XCTUnwrap(view.currentLayout?.textRunBoxes.last)
            let start = CGPoint(x: first.frame.midX, y: first.frame.midY)
            controller.beginLongPress(at: start)
            XCTAssertEqual(view.currentSelection?.semanticRange.end.elementID, "middle")
            if dragHandle {
                controller.finishInteraction()
                controller.beginHandleDrag(.start, at: start)
            }
            controller.extendSelection(to: CGPoint(x: last.frame.maxX, y: last.frame.midY))
            let current = try XCTUnwrap(controller.state.current)
            XCTAssertEqual(current.start.elementID, dragHandle ? "tail" : "first")
            XCTAssertEqual(current.end.elementID, "tail")
            update(includeMiddle: false)
            XCTAssertEqual(controller.state, .idle)
            XCTAssertNil(view.currentSelection)
            XCTAssertFalse(window.subviews.contains { $0 is RichSelectionHandleOverlay })
        }
    }

    func testWindowSelectionOwnershipAndTeardown() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 320))
        let a = RichTextView(frame: window.bounds)
        let b = RichTextView(frame: window.bounds)
        window.addSubview(a)
        window.addSubview(b)
        a.text = "Cell A"
        b.text = "Cell B"
        let first = try enableSelection(in: a)
        let second = try enableSelection(in: b)
        first.beginLongPress(at: CGPoint(x: 5, y: 5))
        let oldOverlay = try XCTUnwrap(window.subviews.first { $0 is RichSelectionHandleOverlay })
        XCTAssertNotNil(a.currentSelection)
        second.beginLongPress(at: CGPoint(x: 5, y: 5))
        XCTAssertNil(a.currentSelection)
        XCTAssertNil(oldOverlay.superview)
        XCTAssertEqual(window.subviews.filter { $0 is RichSelectionHandleOverlay }.count, 1)
        XCTAssertEqual(b.currentSelection?.plainText, "Cell B")
        let otherWindow = UIWindow(frame: window.bounds)
        otherWindow.addSubview(a)
        first.beginLongPress(at: CGPoint(x: 5, y: 5))
        XCTAssertNotNil(a.currentSelection)
        XCTAssertNotNil(b.currentSelection)
        window.addSubview(a)
        XCTAssertNil(a.currentSelection)
        XCTAssertFalse(otherWindow.subviews.contains { $0 is RichSelectionHandleOverlay })
        XCTAssertNotNil(b.currentSelection)
        b.removeFromSuperview()
        XCTAssertNil(b.currentSelection)
        XCTAssertFalse(window.subviews.contains { $0 is RichSelectionHandleOverlay })
        XCTAssertFalse(b.subviews.contains { $0 is RichSelectionHighlightView })
        window.addSubview(b)
        second.beginLongPress(at: CGPoint(x: 5, y: 5))
        b.prepareForReuse()
        XCTAssertNil(b.currentSelection)
        XCTAssertFalse(window.subviews.contains { $0 is RichSelectionHandleOverlay })
    }

    func testViewportRecyclesBitmapsAndKeepsActiveSelection() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 512))
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 12288))
        window.addSubview(view)
        view.text = String(repeating: "Document line\n", count: 800)
        view.initialSelectionPolicy = .currentLine
        let controller = try enableSelection(in: view)
        controller.beginLongPress(at: CGPoint(x: 5, y: 5))
        controller.finishInteraction()
        let selected = try XCTUnwrap(view.currentSelection)
        let highlight = try XCTUnwrap(view.subviews.first { $0 is RichSelectionHighlightView })
        let handles = try XCTUnwrap(window.subviews.first { $0 is RichSelectionHandleOverlay })
        let firstScreen = window.bounds
        func strips() -> [CALayer] {
            (view.layer.sublayers ?? []).filter { $0 !== highlight.layer && $0.contents != nil }
        }
        func update(_ rect: CGRect?, expecting origins: Set<CGFloat>? = nil) async {
            view.updateVisibleRect(rect)
            view.layer.displayIfNeeded()
            if let origins {
                let ready = expectation(for: NSPredicate { _, _ in
                    Set(strips().map { $0.frame.minY }) == origins
                }, evaluatedWith: nil)
                await fulfillment(of: [ready], timeout: 3)
            }
        }
        await update(firstScreen, expecting: [0, 512])
        let first = strips()
        XCTAssertEqual(first.count, 2)
        let top = try XCTUnwrap(first.first { $0.frame.minY == 0 })
        let bitmap = try XCTUnwrap(top.contents as AnyObject?)
        await update(firstScreen.offsetBy(dx: 0, dy: 768), expecting: [0, 512, 1024])
        XCTAssertTrue(top.contents as AnyObject? === bitmap, "Retain strips within one screen of the viewport")
        await update(.zero)
        XCTAssertTrue(top.contents as AnyObject? === bitmap)
        await update(firstScreen.offsetBy(dx: 0, dy: 1280), expecting: [512, 1024, 1536])
        XCTAssertFalse(top.contents as AnyObject? === bitmap, "Release strips beyond the one-screen buffer")
        await update(firstScreen.offsetBy(dx: 0, dy: 8192), expecting: [7680, 8192, 8704])
        XCTAssertTrue(strips().allSatisfy { $0.frame.minY >= 7680 })
        XCTAssertTrue(strips().contains { strip in first.contains { $0 === strip } })
        XCTAssertFalse(top.contents as AnyObject? === bitmap)
        let far = strips()
        await update(firstScreen, expecting: [0, 512])
        let retired = far.filter { $0.superlayer == nil }
        XCTAssertFalse(retired.isEmpty)
        XCTAssertTrue(retired.allSatisfy { $0.contents == nil })
        let restored = try XCTUnwrap(strips().first { $0.frame.minY == 0 })
        let contents = try XCTUnwrap(restored.contents)
        XCTAssertEqual(CFGetTypeID(contents as CFTypeRef), CGImage.typeID)
        let redrawn = contents as! CGImage
        let data = try XCTUnwrap(redrawn.dataProvider?.data) as Data
        XCTAssertTrue(data.contains { $0 != 0 })
        XCTAssertEqual(view.currentSelection?.semanticRange, selected.semanticRange)
        XCTAssertTrue(highlight.superview === view)
        XCTAssertTrue(handles.superview === window)
        controller.beginHandleDrag(.end, at: CGPoint(x: 10, y: 8))
        controller.extendSelection(to: CGPoint(x: 60, y: 80))
        XCTAssertGreaterThan(view.currentSelection?.globalRange.length ?? 0, selected.globalRange.length)
        await update(nil)
        XCTAssertTrue(view.layer.sublayers?.contains { $0 is CATiledLayer } == true)
    }

    func testDisabledSelectionInstallsOnlyContentTap() throws {
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let window = UIWindow(frame: view.bounds)
        window.addSubview(view)
        view.text = "Tap"
        view.clearTextSelection()
        XCTAssertFalse(view.isTextSelectionEnabled)
        XCTAssertEqual(view.gestureRecognizers?.count, 1)
        XCTAssertTrue(view.gestureRecognizers?.first is UITapGestureRecognizer)
        XCTAssertFalse(view.subviews.contains { $0 is RichSelectionHighlightView })
        XCTAssertFalse(window.subviews.contains { $0 is RichSelectionHandleOverlay })
        view.prioritizeSelection(over: UILongPressGestureRecognizer())
        let press = try XCTUnwrap(view.gestureRecognizers?.first { $0 is UILongPressGestureRecognizer })
        XCTAssertFalse(press.isEnabled)
        view.isTextSelectionEnabled = true
        XCTAssertTrue(press.isEnabled)
        view.text = ""
        XCTAssertEqual(press.delegate?.gestureRecognizerShouldBegin?(press), false)
    }

    func testHandlesPassThroughClipAndTrackVerticalScroll() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let list = UIScrollView(frame: CGRect(x: 0, y: 70, width: 320, height: 240))
        let carousel = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        list.contentSize = CGSize(width: 320, height: 800)
        carousel.contentSize = CGSize(width: 900, height: 240)
        list.canCancelContentTouches = true
        carousel.canCancelContentTouches = false
        window.addSubview(list)
        list.addSubview(carousel)
        let view = RichTextView(frame: CGRect(x: 50, y: 70, width: 180, height: 40))
        view.clipsToBounds = true
        carousel.addSubview(view)
        view.text = "Selectable text"
        let controller = try enableSelection(in: view)
        controller.beginLongPress(at: CGPoint(x: 5, y: 5))
        controller.finishInteraction()
        let overlay = try XCTUnwrap(window.subviews.first { $0 is RichSelectionHandleOverlay } as? RichSelectionHandleOverlay)
        let handle = try XCTUnwrap(overlay.subviews.compactMap { $0 as? RichSelectionHandleView }.first { $0.kind == .start })
        XCTAssertTrue(list.canCancelContentTouches)
        XCTAssertFalse(carousel.canCancelContentTouches)
        XCTAssertTrue(overlay.clipsToBounds)
        XCTAssertEqual(overlay.frame, list.frame)
        XCTAssertEqual(overlay.subviews.count, 2)
        XCTAssertTrue(overlay.subviews.allSatisfy { ($0.gestureRecognizers?.first as? UIPanGestureRecognizer)?.maximumNumberOfTouches == 1 })
        let outsideHost = view.convert(CGPoint(x: -8, y: -8), to: window)
        XCTAssertTrue(view.isSelectionHandleTouch(atWindowPoint: outsideHost))
        XCTAssertTrue(overlay.hitTest(overlay.convert(outsideHost, from: window), with: nil) === handle)
        XCTAssertNil(overlay.hitTest(CGPoint(x: 300, y: 200), with: nil))
        let oldY = handle.frame.midY
        list.contentOffset.y = 30
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { abs(handle.frame.midY - (oldY - 30)) < 0.01 }
        }, object: nil)
        await fulfillment(of: [moved], timeout: 3)
        XCTAssertEqual(overlay.frame, list.frame)
        XCTAssertFalse(view.isSelectionHandleTouch(atWindowPoint: CGPoint(x: outsideHost.x, y: list.frame.minY - 1)))
        view.clearTextSelection()
        XCTAssertNil(overlay.superview)
        XCTAssertTrue(list.canCancelContentTouches)
        XCTAssertFalse(carousel.canCancelContentTouches)
    }

    func testHandleDragPreservesCaretOffsetAcrossAdjacentLines() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 220, height: 300))
        view.laysOutAsynchronously = false
        window.addSubview(view)
        view.font = .systemFont(ofSize: 16)
        view.initialSelectionPolicy = .currentLine
        view.text = "Alpha line one\nBravo line two\nCharlie line three"

        let runBox = try XCTUnwrap(view.currentLayout?.textRunBoxes.first)
        XCTAssertEqual(runBox.layout.lines.count, 3)
        let middleLine = runBox.layout.lines[1]
        let controller = try enableSelection(in: view)
        controller.beginLongPress(at: CGPoint(x: middleLine.frame.midX, y: middleLine.frame.midY))
        controller.finishInteraction()
        XCTAssertEqual(view.currentSelection?.plainText, "Bravo line two")

        let overlay = try XCTUnwrap(window.subviews.first { $0 is RichSelectionHandleOverlay } as? RichSelectionHandleOverlay)
        let startHandle = try XCTUnwrap(overlay.subviews.compactMap { $0 as? RichSelectionHandleView }.first { $0.kind == .start })
        let endHandle = try XCTUnwrap(overlay.subviews.compactMap { $0 as? RichSelectionHandleView }.first { $0.kind == .end })

        let startPan = SyntheticPanGesture(target: controller, action: #selector(RichSelectionController.handlePan(_:)))
        startHandle.addGestureRecognizer(startPan)
        // Top dot of start handle sits above line 2 (closer to line 1 vertically).
        let startGrab = startHandle.convert(CGPoint(x: startHandle.bounds.midX, y: startHandle.bounds.minY + 4), to: window)
        startPan.simulatedWindowPoint = startGrab
        startPan.simulatedState = .began
        controller.handlePan(startPan)
        startPan.simulatedWindowPoint = CGPoint(x: startGrab.x + 24, y: startGrab.y)
        startPan.simulatedState = .changed
        controller.handlePan(startPan)
        startPan.simulatedState = .ended
        controller.handlePan(startPan)

        let afterStartDrag = try XCTUnwrap(view.currentSelection)
        XCTAssertGreaterThan(afterStartDrag.globalRange.location, middleLine.range.location)
        XCTAssertLessThan(afterStartDrag.globalRange.location, NSMaxRange(middleLine.range))
        XCTAssertFalse(afterStartDrag.plainText.contains("Alpha"))

        let endPan = SyntheticPanGesture(target: controller, action: #selector(RichSelectionController.handlePan(_:)))
        endHandle.addGestureRecognizer(endPan)
        // Bottom dot of end handle sits below line 2 (closer to line 3 vertically).
        let endGrab = endHandle.convert(CGPoint(x: endHandle.bounds.midX, y: endHandle.bounds.maxY - 4), to: window)
        endPan.simulatedWindowPoint = endGrab
        endPan.simulatedState = .began
        controller.handlePan(endPan)
        endPan.simulatedWindowPoint = CGPoint(x: endGrab.x - 24, y: endGrab.y)
        endPan.simulatedState = .changed
        controller.handlePan(endPan)
        endPan.simulatedState = .ended
        controller.handlePan(endPan)

        let afterEndDrag = try XCTUnwrap(view.currentSelection)
        XCTAssertLessThanOrEqual(NSMaxRange(afterEndDrag.globalRange), NSMaxRange(middleLine.range))
        XCTAssertFalse(afterEndDrag.plainText.contains("Charlie"))
    }

    func testHorizontalDragPastShortHeadingStaysOnHeadingLine() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        view.laysOutAsynchronously = false
        window.addSubview(view)
        view.initialSelectionPolicy = .word
        let doc = RichContentDocument(id: "heading-doc", children: [
            RichContentNode(
                id: "heading",
                type: .heading,
                content: RichHeadingContent(level: 1),
                children: [.text(id: "h-text", "Hi")]
            ),
            .paragraph(
                id: "body",
                text: "This is a much wider paragraph underneath the heading that extends all the way to the right."
            )
        ])
        view.setContent(doc)
        let headingBox = try XCTUnwrap(view.currentLayout?.textRunBoxes.first)
        let controller = try enableSelection(in: view)
        controller.beginLongPress(at: CGPoint(x: headingBox.frame.minX + 2, y: headingBox.frame.midY))
        controller.extendSelection(to: CGPoint(x: 280, y: headingBox.frame.midY))
        XCTAssertEqual(view.currentSelection?.plainText, "Hi")
    }

    func testEmojiSurrogateBoundariesAndCollapsedDragDoNotDropSelection() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        view.laysOutAsynchronously = false
        window.addSubview(view)
        view.font = .systemFont(ofSize: 20)
        view.initialSelectionPolicy = .allContent
        let controller = try enableSelection(in: view)

        view.text = "Hello 👋"
        let firstBox = try XCTUnwrap(view.currentLayout?.textRunBoxes.first)
        controller.beginLongPress(at: CGPoint(x: firstBox.frame.minX + 4, y: firstBox.frame.midY))
        controller.finishInteraction()
        controller.beginHandleDrag(.start, at: CGPoint(x: firstBox.frame.minX, y: firstBox.frame.midY))
        controller.extendSelection(to: CGPoint(x: firstBox.frame.maxX + 20, y: firstBox.frame.midY))
        XCTAssertEqual(view.currentSelection?.plainText, "👋")
        XCTAssertEqual(view.currentSelection?.globalRange, NSRange(location: 6, length: 2))
        controller.finishInteraction()
        view.clearTextSelection()

        view.text = "👋 World"
        let secondBox = try XCTUnwrap(view.currentLayout?.textRunBoxes.first)
        controller.beginLongPress(at: CGPoint(x: secondBox.frame.minX + 4, y: secondBox.frame.midY))
        controller.finishInteraction()
        controller.beginHandleDrag(.end, at: CGPoint(x: secondBox.frame.maxX, y: secondBox.frame.midY))
        controller.extendSelection(to: CGPoint(x: secondBox.frame.minX - 10, y: secondBox.frame.midY))
        XCTAssertEqual(view.currentSelection?.plainText, "👋")
        XCTAssertEqual(view.currentSelection?.globalRange, NSRange(location: 0, length: 2))
    }

    func testSubviewLongPressSelectsTableAndIgnoresControls() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        view.laysOutAsynchronously = false
        window.addSubview(view)
        view.initialSelectionPolicy = .currentLine

        let cell = RichContentNode(id: "cell", type: .tableCell, children: [.paragraph(id: "p", text: "Cell")])
        let row = RichContentNode(id: "row", type: .tableRow, children: [cell])
        view.setContent(RichContentDocument(id: "doc", children: [RichContentNode(id: "table", type: .table, children: [row])]))
        view.layoutIfNeeded()

        let tableBox = try XCTUnwrap(view.currentLayout?.attachmentRunBoxes.first)
        let canvas = try XCTUnwrap(view.subviews.compactMap { ($0 as? RichTableView)?.canvas }.first)
        let controller = try enableSelection(in: view)
        let press = try XCTUnwrap(view.gestureRecognizers?.first { $0 is UILongPressGestureRecognizer })
        XCTAssertTrue(controller.gestureRecognizer(press, shouldReceive: StubTouch(view: canvas)))
        let control = UIControl()
        view.addSubview(control)
        XCTAssertFalse(controller.gestureRecognizer(press, shouldReceive: StubTouch(view: control)))

        controller.beginLongPress(at: CGPoint(x: tableBox.contentFrame.midX, y: tableBox.contentFrame.midY))
        XCTAssertEqual(view.currentSelection?.plainText, "Cell")
    }

    func testHandleOverlayTapDismissesSelectionAndHitAreaIsBounded() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        let view = RichTextView(frame: CGRect(x: 20, y: 40, width: 200, height: 120))
        view.laysOutAsynchronously = false
        window.addSubview(view)
        view.text = "Hi"
        let controller = try enableSelection(in: view)
        controller.beginLongPress(at: CGPoint(x: 4, y: 6))
        controller.finishInteraction()

        let overlay = try XCTUnwrap(window.subviews.first { $0 is RichSelectionHandleOverlay } as? RichSelectionHandleOverlay)
        XCTAssertTrue(overlay.gestureRecognizers?.contains { $0 is UITapGestureRecognizer } == true)
        let farPoint = view.convert(CGPoint(x: 4, y: 60), to: window)
        XCTAssertFalse(view.isSelectionHandleTouch(atWindowPoint: farPoint))

        controller.handleOverlayTap()
        XCTAssertNil(view.currentSelection)
        XCTAssertNil(overlay.superview)
    }

    func testWrapAndCollapseCodeBlockExcludesHeaderAndFooterFromSelection() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 700))
        view.laysOutAsynchronously = false
        window.addSubview(view)
        view.initialSelectionPolicy = .allContent

        let code = (1...20).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        let doc = RichContentDocument(id: "code-doc", children: [
            .paragraph(id: "before", text: "Before"),
            RichContentNode(
                id: "snippet",
                type: .codeBlock,
                content: RichCodeBlockContent(language: "swift"),
                children: [RichContentNode(id: "code-text", type: .text, content: RichTextContent(text: code))]
            ),
            .paragraph(id: "after", text: "After")
        ])
        view.setContent(doc)
        let layout = try XCTUnwrap(view.currentLayout)
        let headerBox = try XCTUnwrap(layout.textRunBoxes.first { $0.id.hasSuffix("/language") })
        let footerBox = try XCTUnwrap(layout.textRunBoxes.first { $0.id.hasSuffix("/view-all") })
        let beforeBox = try XCTUnwrap(layout.textRunBoxes.first { $0.id == "before" })
        XCTAssertFalse(headerBox.isSelectable)
        XCTAssertFalse(footerBox.isSelectable)

        let controller = try enableSelection(in: view)
        controller.beginLongPress(at: CGPoint(x: headerBox.frame.midX, y: headerBox.frame.midY))
        XCTAssertNil(view.currentSelection)
        controller.beginLongPress(at: CGPoint(x: footerBox.frame.midX, y: footerBox.frame.midY))
        XCTAssertNil(view.currentSelection)
        let footerRegion = try XCTUnwrap(layout.interactiveRegions.first { $0.elementID == footerBox.id })
        let footerRect = try XCTUnwrap(footerRegion.rects.first)
        XCTAssertEqual(view.action(at: CGPoint(x: footerRect.midX, y: footerRect.midY)), footerRegion.action)

        controller.beginLongPress(at: CGPoint(x: beforeBox.frame.midX, y: beforeBox.frame.midY))
        let selection = try XCTUnwrap(view.currentSelection)
        XCTAssertEqual(selection.plainText, "Before\n\(code)\nAfter")
        XCTAssertFalse(selection.fragments.contains { $0.elementID.hasSuffix("/language") || $0.elementID.hasSuffix("/view-all") })
        let highlight = try XCTUnwrap(view.subviews.first { $0 is RichSelectionHighlightView })
        let path = try XCTUnwrap((highlight.layer as? CAShapeLayer)?.path)
        let codeBlock = try XCTUnwrap(layout.codeBlockSelectionBoxes.first)
        XCTAssertTrue(path.boundingBoxOfPath.contains(codeBlock.frame.insetBy(dx: 1, dy: 1)))
    }

    func testInlineAttachmentSelectionCopiesInlineWithoutDuplicateRects() throws {
        final class InlineProvider: RichAttachmentViewProvider {
            func makeView() -> UIView { UIView() }
            func updateView(_ view: UIView) {}
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        view.laysOutAsynchronously = false
        window.addSubview(view)
        view.initialSelectionPolicy = .allContent

        let font = UIFont.systemFont(ofSize: 16)
        let prefix = RichTextElement(id: "prefix", attributedText: NSAttributedString(string: "Hello ", attributes: [.font: font]))
        let badge = RichAttachmentElement(
            id: "tag",
            metrics: RichAttachmentMetrics(size: CGSize(width: 24, height: 18)),
            font: font,
            reuseIdentifier: "inline-tag",
            provider: InlineProvider(),
            copyText: "<tag>",
            isSelectable: true,
            display: .inline
        )
        let suffix = RichTextElement(id: "suffix", attributedText: NSAttributedString(string: " world", attributes: [.font: font]))
        let snapshot = RichElementSnapshot(root: RichContainerElement(id: "root", children: [prefix, badge, suffix]))
        view.apply(snapshot)

        let controller = try enableSelection(in: view)
        let textBox = try XCTUnwrap(view.currentLayout?.textRunBoxes.first)
        XCTAssertTrue(view.currentLayout?.attachmentRunBoxes.first?.isInlineOverlay == true)
        controller.beginLongPress(at: CGPoint(x: textBox.frame.minX + 4, y: textBox.frame.midY))
        XCTAssertEqual(view.currentSelection?.plainText, "Hello <tag> world")

        let highlight = try XCTUnwrap(view.subviews.first { $0 is RichSelectionHighlightView })
        let path = try XCTUnwrap((highlight.layer as? CAShapeLayer)?.path)
        var subpathCount = 0
        path.applyWithBlock { element in
            if element.pointee.type == .moveToPoint { subpathCount += 1 }
        }
        XCTAssertEqual(subpathCount, 1)
    }

    func testSetContentSkipsRedundantLayoutForIdenticalDocumentAndRefreshesOnChanges() throws {
        final class TestResolver: RichContentPresentationResolving {
            let inputs: Int
            init(inputs: Int) { self.inputs = inputs }
        }
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 240, height: 100))
        view.laysOutAsynchronously = false
        let doc = RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "abc")])
        let resolver1 = TestResolver(inputs: 1)

        view.setContent(doc, configuration: .standard, resolver: resolver1)
        let initial = try XCTUnwrap(view.currentLayout)

        view.setContent(RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "abc")]),
                        configuration: .standard,
                        resolver: TestResolver(inputs: 1))
        XCTAssertTrue(view.currentLayout === initial)

        // Equal-length text replacement
        view.setContent(RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "abd")]),
                        configuration: .standard,
                        resolver: resolver1)
        let afterText = try XCTUnwrap(view.currentLayout)
        XCTAssertFalse(afterText === initial)
        XCTAssertEqual(afterText.textRunBoxes.first?.text.string, "abd")

        // Style change
        view.setContent(RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "abd", style: RichTextStyle(bold: true))]),
                        configuration: .standard,
                        resolver: resolver1)
        let afterStyle = try XCTUnwrap(view.currentLayout)
        XCTAssertFalse(afterStyle === afterText)

        // Configuration change
        let altFont = UIFont.systemFont(ofSize: 20)
        let altConfig = RichTextView.Configuration(font: altFont)
        view.setContent(RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "abd", style: RichTextStyle(bold: true))]),
                        configuration: altConfig,
                        resolver: resolver1)
        let afterConfig = try XCTUnwrap(view.currentLayout)
        XCTAssertFalse(afterConfig === afterStyle)

        // Resolver inputs change
        view.setContent(RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "abd", style: RichTextStyle(bold: true))]),
                        configuration: altConfig,
                        resolver: TestResolver(inputs: 2))
        let afterResolver = try XCTUnwrap(view.currentLayout)
        XCTAssertFalse(afterResolver === afterConfig)

        // Width change
        view.bounds.size.width = 180
        view.setContent(RichContentDocument(id: "doc", children: [.paragraph(id: "p", text: "abd", style: RichTextStyle(bold: true))]),
                        configuration: altConfig,
                        resolver: TestResolver(inputs: 2))
        let afterWidth = try XCTUnwrap(view.currentLayout)
        XCTAssertFalse(afterWidth === afterResolver)
        XCTAssertEqual(afterWidth.constrainedSize.width, 180)
    }

    func testCodeBlockAndTableSelectAsWholeBlocksWithRoundedHighlight() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 360, height: 800))
        let markdown = """
        Intro line

        ```python
        import matplotlib.pyplot as plt
        x = [1, 2, 3]
        print(x)
        ```

        | A | B |
        | --- | --- |
        | 1 | 2 |
        """
        let view = RichTextView(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        view.laysOutAsynchronously = false
        view.isTextSelectionEnabled = true
        view.initialSelectionPolicy = .word
        window.addSubview(view)
        view.setMarkdown(markdown)
        view.layoutIfNeeded()

        let layout = try XCTUnwrap(view.currentLayout)
        let codeBlock = try XCTUnwrap(layout.codeBlockSelectionBoxes.first)
        XCTAssertGreaterThan(codeBlock.frame.height, 40)
        XCTAssertEqual(codeBlock.copyText, "import matplotlib.pyplot as plt\nx = [1, 2, 3]\nprint(x)")

        let tableAttachment = try XCTUnwrap(layout.attachmentRunBoxes.first {
            $0.element.provider is RichTableViewProvider
        })
        XCTAssertTrue(tableAttachment.globalRange.length > 0)

        let controller = try enableSelection(in: view)
        // Long-pressing inside the code block selects the entire code block as a single atomic unit.
        controller.beginLongPress(at: CGPoint(x: codeBlock.frame.midX, y: codeBlock.frame.midY))
        controller.finishInteraction()
        let codeSelection = try XCTUnwrap(view.currentSelection)
        XCTAssertEqual(codeSelection.globalRange, codeBlock.globalRange)
        XCTAssertEqual(codeSelection.plainText, codeBlock.copyText)

        let highlightLayer = try XCTUnwrap(
            view.subviews.compactMap { $0 as? RichSelectionHighlightView }.first?.layer as? CAShapeLayer
        )
        let codePathBounds = try XCTUnwrap(highlightLayer.path?.boundingBoxOfPath)
        XCTAssertTrue(codePathBounds.contains(codeBlock.frame.insetBy(dx: 1, dy: 1)))

        // Extending selection into the table selects the whole table block as well.
        controller.beginLongPress(at: CGPoint(x: codeBlock.frame.midX, y: codeBlock.frame.midY))
        controller.extendSelection(to: CGPoint(x: tableAttachment.contentFrame.midX, y: tableAttachment.contentFrame.maxY - 2))
        controller.finishInteraction()
        let combinedPathBounds = try XCTUnwrap(highlightLayer.path?.boundingBoxOfPath)
        XCTAssertTrue(combinedPathBounds.contains(codeBlock.frame.insetBy(dx: 1, dy: 1)))
        XCTAssertTrue(combinedPathBounds.contains(tableAttachment.contentFrame.insetBy(dx: 1, dy: 1)))
    }

    private func enableSelection(in view: RichTextView) throws -> RichSelectionController {
        view.isTextSelectionEnabled = true
        let press = try XCTUnwrap(view.gestureRecognizers?.first { $0 is UILongPressGestureRecognizer })
        return try XCTUnwrap(press.delegate as? RichSelectionController)
    }
}

private final class SyntheticPanGesture: UIPanGestureRecognizer {
    var simulatedState: UIGestureRecognizer.State = .possible
    var simulatedWindowPoint: CGPoint = .zero

    override var state: UIGestureRecognizer.State {
        get { simulatedState }
        set { simulatedState = newValue }
    }

    override func location(in view: UIView?) -> CGPoint {
        view.map { $0.convert(simulatedWindowPoint, from: nil) } ?? simulatedWindowPoint
    }
}

private final class StubTouch: UITouch {
    private let targetView: UIView

    init(view: UIView) {
        targetView = view
        super.init()
    }

    override var view: UIView? { targetView }
}
#endif
