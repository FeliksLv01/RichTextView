import CoreGraphics
import Foundation
import MarkdownSyntax
import RichTextView
#if os(macOS)
import AppKit
private typealias StreamTraits = NSAppearance
private extension RichTextView {
    var traitCollection: NSAppearance { effectiveAppearance }
}
private extension NSAppearance {
    func performAsCurrent(_ body: () -> Void) { performAsCurrentDrawingAppearance(body) }
}
#else
import UIKit
private typealias StreamTraits = UITraitCollection
#endif

/// Configuration for a high-level ``RichMarkdownStreamSession``.
public struct RichMarkdownStreamOptions {
    public enum Pacing: Equatable, Sendable {
        /// Render each appended chunk as soon as it arrives.
        case immediate
        /// Reveal visible units at a steady rate regardless of chunk sizes.
        case typewriter(unitsPerSecond: Double = 50, maximumStep: Int = 4, revealsMathSource: Bool = false)
    }

    public var documentID: String
    public var imageSize: CGSize
    public var previews: RichMarkdownPreviews
    public var markdownOptions: MarkdownOptions
    /// Overrides the view's configuration for this session.
    public var configuration: RichTextViewConfiguration?
    public var resolver: (any RichContentPresentationResolving)?
    public var registry: RichContentElementBuilderRegistry?
    public var pacing: Pacing
    /// Enables `RichTextView.animatesStreamingChanges` while active and disables it on completion.
    public var animatesStreamingChanges: Bool

    public init(
        documentID: String = UUID().uuidString,
        imageSize: CGSize = RichMarkdownParser.defaultImageSize,
        previews: RichMarkdownPreviews = .all,
        configuration: RichTextViewConfiguration? = nil,
        resolver: (any RichContentPresentationResolving)? = nil,
        registry: RichContentElementBuilderRegistry? = nil,
        pacing: Pacing = .immediate,
        animatesStreamingChanges: Bool = true,
        markdownOptions: MarkdownOptions = .standard
    ) {
        self.documentID = documentID
        self.imageSize = imageSize
        self.previews = previews
        self.markdownOptions = markdownOptions
        self.configuration = configuration
        self.resolver = resolver
        self.registry = registry
        self.pacing = pacing
        self.animatesStreamingChanges = animatesStreamingChanges
    }
}

/// Snapshot of a rendered streaming frame produced by ``RichMarkdownStreamSession``.
public struct RichMarkdownStreamUpdate: Sendable {
    public let document: RichContentDocument
    public let layout: RichTextLayout
    public let visibleUnitCount: Int
    public let availableUnitCount: Int
    public let isComplete: Bool
}

/// Manages incremental Markdown parsing, optional typewriter pacing, background
/// layout, and applying frames to a ``RichTextView``.
@MainActor
public final class RichMarkdownStreamSession {
    public private(set) var isComplete = false
    public private(set) var isCancelled = false
    public var onUpdate: ((RichMarkdownStreamUpdate) -> Void)?

    private weak var view: RichTextView?
    private let options: RichMarkdownStreamOptions
    private let pipeline: Pipeline
    private var pending: [(text: String, isFinal: Bool)] = []
    private var inputFinished = false
    private var explicitWidth: CGFloat?
    private var needsRelayout = false
    private var task: Task<Void, Never>?
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: DisplayLinkProxy?

    public init(
        view: RichTextView,
        options: RichMarkdownStreamOptions = .init(),
        onUpdate: ((RichMarkdownStreamUpdate) -> Void)? = nil
    ) {
        self.view = view
        self.options = options
        self.onUpdate = onUpdate
        self.pipeline = Pipeline(options: options, configuration: options.configuration ?? view.configuration)
        if options.animatesStreamingChanges { view.animatesStreamingChanges = true }
    }

    deinit {
        displayLink?.invalidate()
        task?.cancel()
    }

    public func append(_ chunk: String) {
        guard !isCancelled, !inputFinished, !chunk.isEmpty else { return }
        pending.append((chunk, false))
        schedule()
    }

    public func finish(_ finalChunk: String = "") {
        guard !isCancelled, !inputFinished else { return }
        inputFinished = true
        pending.append((finalChunk, true))
        schedule()
    }

    public func updateLayout(constrainedWidth: CGFloat? = nil) {
        if let constrainedWidth { explicitWidth = constrainedWidth }
        guard !isCancelled else { return }
        needsRelayout = true
        schedule()
    }

    public func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        pending.removeAll()
        stopDisplayLink()
        task?.cancel()
        task = nil
        if options.animatesStreamingChanges { view?.animatesStreamingChanges = false }
    }

    private var currentWidth: CGFloat { explicitWidth ?? view?.bounds.width ?? 0 }

    private func schedule() {
        guard !isCancelled else { return }
        if case .typewriter = options.pacing, !isComplete {
            startDisplayLinkIfNeeded()
        } else {
            runPass(at: nil)
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, !isComplete, !isCancelled else { return }
        let proxy = DisplayLinkProxy(target: self)
        #if os(macOS)
        // A detached view does not receive display ticks during prelayout.
        guard let link = (view?.window?.screen ?? NSScreen.main)?.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:))) else { return }
        #else
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        #endif
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    fileprivate func runPass(at timestamp: TimeInterval?) {
        guard !isCancelled, task == nil else { return }
        guard let view else { cancel(); return }
        guard timestamp != nil || !pending.isEmpty || needsRelayout else { return }
        let width = currentWidth
        guard width > 0 else { return }

        let chunks = pending
        pending.removeAll(keepingCapacity: true)
        let traits = view.traitCollection
        needsRelayout = false

        task = Task { [weak self, pipeline] in
            let update = await pipeline.step(chunks: chunks, at: timestamp, width: width, traits: traits)
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            guard !self.isCancelled, let view = self.view else { return }

            let widthChanged = self.currentWidth > 0 && self.currentWidth != width
            let traitsChanged = view.traitCollection != traits
            let isStale = widthChanged || traitsChanged

            if isStale {
                self.needsRelayout = true
            } else {
                if self.currentWidth > 0 { self.needsRelayout = false }
                if let update {
                    view.apply(update.layout)
                    if update.isComplete {
                        self.isComplete = true
                        self.stopDisplayLink()
                        if self.options.animatesStreamingChanges { view.animatesStreamingChanges = false }
                    }
                    self.onUpdate?(update)
                }
            }

            if self.needsRelayout && self.currentWidth > 0 {
                self.runPass(at: nil)
            } else if timestamp == nil, !self.pending.isEmpty {
                self.runPass(at: nil)
            }
        }
    }
}

private final class DisplayLinkProxy: NSObject {
    weak var target: RichMarkdownStreamSession?
    init(target: RichMarkdownStreamSession) { self.target = target }

    @objc func tick(_ link: CADisplayLink) {
        MainActor.assumeIsolated { target?.runPass(at: link.targetTimestamp) }
    }
}

private actor Pipeline {
    private var stream: RichMarkdownStream
    private var writer: RichContentTypewriter?
    private let renderer: RichContentRenderer
    private let engine = RichTextLayoutEngine.IncrementalSession()
    private let configuration: RichTextViewConfiguration
    private let resolver: (any RichContentPresentationResolving)?

    private struct RenderedState: Equatable {
        let document: RichContentDocument
        let width: CGFloat
        let traits: StreamTraits
        let isComplete: Bool
        let resolverInputs: AnyHashable?
    }

    private var lastFrame: RichContentRevealResult?
    private var isFinished = false
    private var lastRendered: RenderedState?

    init(options: RichMarkdownStreamOptions, configuration: RichTextViewConfiguration) {
        stream = RichMarkdownStream(
            documentID: options.documentID,
            imageSize: options.imageSize,
            previews: options.previews,
            markdownOptions: options.markdownOptions
        )
        renderer = RichContentRenderer(registry: options.registry)
        self.configuration = configuration
        resolver = options.resolver
        if case let .typewriter(ups, maxStep, math) = options.pacing {
            writer = RichContentTypewriter(unitsPerSecond: ups, maximumStep: maxStep, revealsMathSource: math)
        }
    }

    func step(
        chunks: [(text: String, isFinal: Bool)],
        at timestamp: TimeInterval?,
        width: CGFloat,
        traits: StreamTraits
    ) -> RichMarkdownStreamUpdate? {
        for chunk in chunks {
            let update = stream.append(chunk.text, isFinal: chunk.isFinal)
            writer?.receive(update.document, replaceFrom: update.replaceFrom, isFinal: chunk.isFinal)
            if writer == nil {
                let units = RichContentDocumentRevealProjector().unitCount(in: update.document)
                lastFrame = RichContentRevealResult(document: update.document, visibleUnitCount: units, totalUnitCount: units)
            }
            if chunk.isFinal { isFinished = true }
        }

        if let timestamp, var writer {
            if let next = writer.frame(at: timestamp) {
                lastFrame = next
            }
            self.writer = writer
        }

        guard let frame = lastFrame, !Task.isCancelled else { return nil }
        let complete = writer?.isComplete ?? isFinished
        let target = RenderedState(
            document: frame.document,
            width: width,
            traits: traits,
            isComplete: complete,
            resolverInputs: resolver.map { AnyHashable($0.inputs) }
        )
        if configuration.textForegroundColorResolver == nil,
           configuration.leadingElements.isEmpty,
           lastRendered == target {
            return nil
        }

        var layout: RichTextLayout?
        traits.performAsCurrent {
            let snapshot = renderer.render(
                document: frame.document,
                constrainedWidth: width,
                configuration: configuration,
                resolver: resolver,
                streaming: !complete
            ).snapshot
            layout = engine.layout(snapshot: snapshot, constrainedTo: CGSize(width: width, height: .greatestFiniteMagnitude))
        }
        guard let layout else { return nil }
        lastRendered = target
        return RichMarkdownStreamUpdate(
            document: frame.document,
            layout: layout,
            visibleUnitCount: frame.visibleUnitCount,
            availableUnitCount: frame.totalUnitCount,
            isComplete: complete
        )
    }
}
