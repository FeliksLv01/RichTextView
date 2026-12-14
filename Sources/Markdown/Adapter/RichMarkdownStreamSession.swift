import CoreGraphics
import Foundation
import RichTextView
import UIKit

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
    public var renderingConfiguration: RichContentRenderingConfiguration
    public var resolver: (any RichContentPresentationResolving)?
    public var registry: RichContentElementBuilderRegistry?
    public var pacing: Pacing
    /// Enables `RichTextView.animatesStreamingChanges` while the session is active
    /// and disables it automatically once the final frame is displayed.
    public var animatesStreamingChanges: Bool

    public init(
        documentID: String = UUID().uuidString,
        imageSize: CGSize = RichMarkdownParser.defaultImageSize,
        previews: RichMarkdownPreviews = .all,
        renderingConfiguration: RichContentRenderingConfiguration = .standard,
        resolver: (any RichContentPresentationResolving)? = nil,
        registry: RichContentElementBuilderRegistry? = nil,
        pacing: Pacing = .immediate,
        animatesStreamingChanges: Bool = true
    ) {
        self.documentID = documentID
        self.imageSize = imageSize
        self.previews = previews
        self.renderingConfiguration = renderingConfiguration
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
/// rendering/layout, and applying frames to a ``RichTextView``.
///
/// Retain one session per streaming message and feed only newly arrived chunks:
/// ```swift
/// let session = richTextView.makeMarkdownStream(paced: true)
/// session.append("# Hello\n\n")
/// session.append("**World**")
/// session.finish()
/// ```
@MainActor
public final class RichMarkdownStreamSession {
    public private(set) var isComplete = false
    public private(set) var isCancelled = false
    public var onUpdate: ((RichMarkdownStreamUpdate) -> Void)?

    private weak var view: RichTextView?
    private let options: RichMarkdownStreamOptions
    private let pipeline: Pipeline
    private var pendingChunks: [(text: String, isFinal: Bool)] = []
    private var inputFinished = false
    private var explicitWidth: CGFloat?
    private var needsRelayout = false
    private var inFlightTask: Task<Void, Never>?
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: DisplayLinkProxy?
    private var managedStreamingAnimation = false

    public init(
        view: RichTextView,
        options: RichMarkdownStreamOptions = .init(),
        onUpdate: ((RichMarkdownStreamUpdate) -> Void)? = nil
    ) {
        self.view = view
        self.options = options
        self.onUpdate = onUpdate
        self.pipeline = Pipeline(options: options)
        if options.animatesStreamingChanges {
            view.animatesStreamingChanges = true
            managedStreamingAnimation = true
        }
    }

    deinit {
        displayLink?.invalidate()
        inFlightTask?.cancel()
    }

    /// Appends a new Markdown chunk to the stream.
    public func append(_ chunk: String) {
        guard !isCancelled, !inputFinished, !chunk.isEmpty else { return }
        pendingChunks.append((chunk, false))
        scheduleWork()
    }

    /// Marks the stream as finished, optionally appending a final chunk.
    /// The final frame always renders using the unmodified original Markdown.
    public func finish(_ finalChunk: String = "") {
        guard !isCancelled, !inputFinished else { return }
        inputFinished = true
        pendingChunks.append((finalChunk, true))
        scheduleWork()
    }

    /// Re-lays out the latest rendered document when the container width or
    /// trait collection changes (or after the view first receives a non-zero width).
    public func updateLayout(constrainedWidth: CGFloat? = nil) {
        if let constrainedWidth {
            explicitWidth = constrainedWidth
        }
        guard !isCancelled else { return }
        needsRelayout = true
        scheduleWork()
    }

    /// Cancels any pending work and stops display-link pacing.
    public func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        pendingChunks.removeAll()
        stopDisplayLink()
        inFlightTask?.cancel()
        inFlightTask = nil
        if managedStreamingAnimation {
            view?.animatesStreamingChanges = false
            managedStreamingAnimation = false
        }
    }

    private var currentWidth: CGFloat {
        explicitWidth ?? view?.bounds.width ?? 0
    }

    private func scheduleWork() {
        guard !isCancelled else { return }
        switch options.pacing {
        case .immediate:
            runImmediatePassIfNeeded()
        case .typewriter:
            startDisplayLinkIfNeeded()
            if isComplete, needsRelayout {
                runImmediatePassIfNeeded()
            }
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, !isComplete, !isCancelled else { return }
        let proxy = DisplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard !isCancelled, !isComplete, inFlightTask == nil else { return }
        guard let view else {
            cancel()
            return
        }
        let width = currentWidth
        guard width > 0 else { return }
        let chunks = drainPendingChunks()
        let traits = view.traitCollection
        let timestamp = link.targetTimestamp
        needsRelayout = false

        inFlightTask = Task { [weak self, pipeline] in
            let update = await pipeline.stepTypewriter(
                chunks: chunks,
                at: timestamp,
                width: width,
                traits: traits
            )
            guard let self, !Task.isCancelled else { return }
            self.finishPass(update: update, renderedWidth: width)
        }
    }

    private func runImmediatePassIfNeeded() {
        guard !isCancelled, inFlightTask == nil else { return }
        guard let view else {
            cancel()
            return
        }
        guard !pendingChunks.isEmpty || needsRelayout else { return }
        let width = currentWidth
        guard width > 0 else { return }
        let chunks = drainPendingChunks()
        let traits = view.traitCollection
        needsRelayout = false

        inFlightTask = Task { [weak self, pipeline] in
            let update = await pipeline.stepImmediate(
                chunks: chunks,
                width: width,
                traits: traits
            )
            guard let self, !Task.isCancelled else { return }
            self.finishPass(update: update, renderedWidth: width)
        }
    }

    private func drainPendingChunks() -> [(text: String, isFinal: Bool)] {
        guard !pendingChunks.isEmpty else { return [] }
        let drained = pendingChunks
        pendingChunks.removeAll(keepingCapacity: true)
        return drained
    }

    private func finishPass(update: RichMarkdownStreamUpdate?, renderedWidth: CGFloat) {
        inFlightTask = nil
        guard !isCancelled, let view else { return }

        if let update {
            view.apply(update.layout)
            if update.isComplete {
                isComplete = true
                stopDisplayLink()
                if managedStreamingAnimation {
                    view.animatesStreamingChanges = false
                    managedStreamingAnimation = false
                }
            }
            onUpdate?(update)
        }

        let latestWidth = currentWidth
        if latestWidth > 0, abs(latestWidth - renderedWidth) > 0.5 {
            needsRelayout = true
        }

        if case .immediate = options.pacing {
            if !pendingChunks.isEmpty || needsRelayout {
                runImmediatePassIfNeeded()
            }
        } else if isComplete, needsRelayout {
            runImmediatePassIfNeeded()
        }
    }
}

private final class DisplayLinkProxy: NSObject {
    weak var target: RichMarkdownStreamSession?

    init(target: RichMarkdownStreamSession) {
        self.target = target
    }

    @objc func tick(_ link: CADisplayLink) {
        MainActor.assumeIsolated {
            target?.handleDisplayLinkTick(link)
        }
    }
}

private actor Pipeline {
    private var stream: RichMarkdownStream
    private var writer: RichContentTypewriter?
    private let renderer: RichContentRenderer
    private let engine = RichTextLayoutEngine.IncrementalSession()
    private let configuration: RichContentRenderingConfiguration
    private let resolver: (any RichContentPresentationResolving)?

    private var latestDocument: RichContentDocument?
    private var latestVisibleCount = 0
    private var latestAvailableCount = 0
    private var streamFinished = false
    private var lastWidth: CGFloat = 0
    private var lastTraits: UITraitCollection?

    init(options: RichMarkdownStreamOptions) {
        self.stream = RichMarkdownStream(
            documentID: options.documentID,
            imageSize: options.imageSize,
            previews: options.previews
        )
        self.renderer = RichContentRenderer(registry: options.registry)
        self.configuration = options.renderingConfiguration
        self.resolver = options.resolver
        if case let .typewriter(unitsPerSecond, maximumStep, revealsMathSource) = options.pacing {
            self.writer = RichContentTypewriter(
                unitsPerSecond: unitsPerSecond,
                maximumStep: maximumStep,
                revealsMathSource: revealsMathSource
            )
        }
    }

    func stepImmediate(
        chunks: [(text: String, isFinal: Bool)],
        width: CGFloat,
        traits: UITraitCollection
    ) -> RichMarkdownStreamUpdate? {
        var didChangeDocument = false
        for chunk in chunks {
            let update = stream.append(chunk.text, isFinal: chunk.isFinal)
            latestDocument = update.document
            if chunk.isFinal {
                streamFinished = true
            }
            didChangeDocument = true
        }

        guard let document = latestDocument else { return nil }
        let geometryChanged = abs(lastWidth - width) > 0.5 || lastTraits != traits
        guard didChangeDocument || geometryChanged else { return nil }

        let unitCount = RichContentDocumentRevealProjector().unitCount(in: document)
        latestVisibleCount = unitCount
        latestAvailableCount = unitCount
        return render(
            document: document,
            visibleUnitCount: unitCount,
            availableUnitCount: unitCount,
            isComplete: streamFinished,
            width: width,
            traits: traits
        )
    }

    func stepTypewriter(
        chunks: [(text: String, isFinal: Bool)],
        at timestamp: TimeInterval,
        width: CGFloat,
        traits: UITraitCollection
    ) -> RichMarkdownStreamUpdate? {
        guard var writer else { return nil }
        for chunk in chunks {
            let update = stream.append(chunk.text, isFinal: chunk.isFinal)
            writer.receive(update.document, replaceFrom: update.replaceFrom, isFinal: chunk.isFinal)
            if chunk.isFinal {
                streamFinished = true
            }
        }

        let nextFrame = writer.frame(at: timestamp)
        let isComplete = writer.isComplete
        self.writer = writer

        if let nextFrame {
            latestDocument = nextFrame.document
            latestVisibleCount = nextFrame.visibleUnitCount
            latestAvailableCount = nextFrame.totalUnitCount
        } else if abs(lastWidth - width) <= 0.5 && lastTraits == traits {
            return nil
        }

        guard let document = latestDocument else { return nil }
        return render(
            document: document,
            visibleUnitCount: latestVisibleCount,
            availableUnitCount: latestAvailableCount,
            isComplete: isComplete,
            width: width,
            traits: traits
        )
    }

    private func render(
        document: RichContentDocument,
        visibleUnitCount: Int,
        availableUnitCount: Int,
        isComplete: Bool,
        width: CGFloat,
        traits: UITraitCollection
    ) -> RichMarkdownStreamUpdate? {
        guard !Task.isCancelled else { return nil }
        lastWidth = width
        lastTraits = traits
        var layout: RichTextLayout?
        traits.performAsCurrent {
            let snapshot = renderer.render(
                document: document,
                constrainedWidth: width,
                configuration: configuration,
                resolver: resolver,
                streaming: !isComplete
            ).snapshot
            layout = engine.layout(
                snapshot: snapshot,
                constrainedTo: CGSize(width: width, height: .greatestFiniteMagnitude)
            )
        }
        guard let layout else { return nil }
        return RichMarkdownStreamUpdate(
            document: document,
            layout: layout,
            visibleUnitCount: visibleUnitCount,
            availableUnitCount: availableUnitCount,
            isComplete: isComplete
        )
    }
}
