#if os(macOS)
import AppKit

/// Owns only this view's pixels. Large documents allocate tiles near the viewport.
@MainActor
final class RichMacDisplay {
    fileprivate struct Target: Equatable, Sendable {
        let layout: ObjectIdentifier
        let size: CGSize
        let scale: CGFloat
        let space: CGColorSpace
        let appearance: NSAppearance.Name
    }

    // CGRect only gained Hashable conformance in macOS 15.
    private struct Tile: Hashable {
        let frame: CGRect
        func hash(into hasher: inout Hasher) {
            hasher.combine(frame.minX)
            hasher.combine(frame.minY)
        }
    }

    fileprivate final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var active = true
        private var visible: Bool

        let images: [String: NSImage]
        init(visible: Bool, images: [String: NSImage]) {
            self.visible = visible
            self.images = images
        }
        var isCancelled: Bool { lock.withLock { !active } }
        var isVisible: Bool { lock.withLock { active && visible } }
        func prioritize(_ value: Bool) { lock.withLock { visible = value } }
        func cancel() { lock.withLock { active = false } }
    }

    // Keep small messages independent of an expensive tile that is already drawing.
    private static let bitmapQueues = (0..<2).map {
        DispatchQueue(label: "com.richtextview.macos.display.\($0)", qos: .userInteractive)
    }
    private static var nextQueue = 0

    fileprivate static func enqueueBitmap(_ render: @escaping @Sendable () -> Void) {
        let queue = bitmapQueues[nextQueue]
        nextQueue = (nextQueue + 1) % bitmapQueues.count
        queue.async(execute: render)
    }

    private nonisolated static let edge: CGFloat = 512
    private static let fallbackSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private var target: Target?
    private var bitmapJob: Job?
    private var pendingPreload: RichTextPreload?
    private var jobs: [Tile: Job] = [:]
    private var tiles: [Tile: CALayer] = [:]
    private var lastWindow: TileWindow?
    private(set) var layer: CALayer?

    static func needsTiles(_ size: CGSize) -> Bool {
        size.width > 1024 || size.height > 1024
    }

    private struct TileWindow: Equatable {
        let visible: CGRect
        let prefetch: CGRect
        let keep: CGRect

        init(viewport: CGRect, document: CGRect) {
            func aligned(_ rect: CGRect) -> CGRect {
                let area = rect.intersection(document)
                guard !area.isEmpty else { return .null }
                let grid = area.applying(CGAffineTransform(scaleX: 1 / edge, y: 1 / edge)).integral
                return grid.applying(CGAffineTransform(scaleX: edge, y: edge)).intersection(document)
            }
            let rect = viewport.intersection(document)
            guard !rect.isEmpty else {
                visible = .null
                prefetch = .null
                keep = .null
                return
            }
            visible = aligned(rect)
            // Limit overscan even when a window spans several displays.
            let dx = min(rect.width, edge)
            let dy = min(rect.height, edge)
            prefetch = aligned(rect.insetBy(dx: -dx / 2, dy: -dy / 2))
            keep = aligned(rect.insetBy(dx: -dx, dy: -dy))
        }
    }

    func reset(keepingBitmap: Bool = false) {
        guard target != nil else { return }
        bitmapJob?.cancel()
        bitmapJob = nil
        pendingPreload = nil
        for job in jobs.values { job.cancel() }
        jobs.removeAll()
        target = nil
        lastWindow = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !keepingBitmap { layer?.contents = nil }
        layer?.sublayers = nil
        tiles.removeAll()
        CATransaction.commit()
    }

    fileprivate static func target(for view: NSView, layout: RichTextLayout, size: CGSize) -> Target {
        let screen = view.window?.screen ?? NSScreen.main
        let space = view.window?.colorSpace?.cgColorSpace ?? screen?.colorSpace?.cgColorSpace
        return Target(layout: ObjectIdentifier(layout), size: size,
                          scale: view.window?.backingScaleFactor ?? screen?.backingScaleFactor ?? 2,
                          space: space.flatMap { $0.model == .rgb ? $0 : nil } ?? Self.fallbackSpace,
                          appearance: view.effectiveAppearance.name)
    }

    func update(view: NSView, layout: RichTextLayout, images: [String: NSImage],
                viewport: CGRect?, dirty: [CGRect]? = nil, preload: RichTextPreload? = nil) {
        let size = view.bounds.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              let root = view.layer else { reset(); return }
        let document = CGRect(origin: .zero, size: size)
        let tiled = Self.needsTiles(size)
        let rect = viewport ?? (tiled ? view.visibleRect : document)
        guard !rect.intersection(document).isEmpty else {
            if target != nil { reset() }
            return
        }
        let next = Self.target(for: view, layout: layout, size: size)
        let changed = target != next
        if changed {
            reset(keepingBitmap: !tiled && target?.layout == next.layout)
            target = next
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let content = layer ?? CALayer()
            if content.superlayer !== root { root.insertSublayer(content, at: 0) }
            content.frame = view.bounds
            content.contentsScale = next.scale
            layer = content
            if let preload, preload.layout === layout, preload.target == next, images.isEmpty {
                let image = preload.display { [weak self, weak preload] image in
                    guard let self, let preload, self.pendingPreload === preload else { return }
                    self.pendingPreload = nil
                    self.present(image)
                }
                if let image {
                    content.contents = image
                } else {
                    pendingPreload = preload
                }
                CATransaction.commit()
                return
            }
            CATransaction.commit()
        }
        if !tiled {
            guard changed || dirty != nil || (bitmapJob == nil && pendingPreload == nil && layer?.contents == nil) else { return }
            pendingPreload = nil
            bitmapJob?.cancel()
            let job = Job(visible: true, images: images)
            bitmapJob = job
            Self.enqueueBitmap { [weak self, weak job, weak layout] in
                guard let job, let layout, !job.isCancelled else { return }
                let image = Self.render(document, target: next, layout: layout, job: job)
                guard !job.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, bitmapJob === job else { return }
                    bitmapJob = nil
                    present(image)
                }
            }
            return
        }
        let window = TileWindow(viewport: rect, document: document)
        guard lastWindow != window || dirty != nil else { return }
        lastWindow = window
        func invalid(_ frame: CGRect) -> Bool {
            dirty?.contains(where: { !$0.intersection(frame).isEmpty }) == true
        }
        for (key, job) in jobs {
            let frame = key.frame
            let outside = window.prefetch.intersection(frame).isEmpty
            if outside || invalid(frame) {
                // A tile may still show the previous image while a replacement is pending.
                // If that replacement is cancelled, never reuse the stale pixels on return.
                if outside { tiles.removeValue(forKey: key)?.removeFromSuperlayer() }
                job.cancel()
                jobs[key] = nil
            } else {
                job.prioritize(!window.visible.intersection(frame).isEmpty)
            }
        }
        for (key, tile) in tiles where window.keep.intersection(key.frame).isEmpty ||
            (invalid(key.frame) && window.prefetch.intersection(key.frame).isEmpty) {
            tile.removeFromSuperlayer()
            tiles[key] = nil
        }
        var required: [CGRect] = []
        for y in stride(from: window.prefetch.minY, to: window.prefetch.maxY, by: Self.edge) {
            for x in stride(from: window.prefetch.minX, to: window.prefetch.maxX, by: Self.edge) {
                let frame = CGRect(x: x, y: y, width: Self.edge, height: Self.edge).intersection(document)
                let key = Tile(frame: frame)
                if jobs[key] == nil && (tiles[key] == nil || invalid(frame)) { required.append(frame) }
            }
        }
        for visible in [true, false] {
            for frame in required where !window.visible.intersection(frame).isEmpty == visible {
                enqueue(frame, target: next, layout: layout, images: images, visible: visible)
            }
        }
    }

    private func present(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        CATransaction.commit()
    }

    private func enqueue(_ frame: CGRect, target: Target, layout: RichTextLayout,
                         images: [String: NSImage], visible: Bool) {
        let key = Tile(frame: frame)
        let job = Job(visible: visible, images: images)
        jobs[key] = job
        RichDisplayWorker.shared.async(priority: visible ? .visible : .prefetch,
                                       isStillVisible: { [weak job] in job?.isVisible == true }) { [weak self, weak job, weak layout] in
            guard let job, let layout, !job.isCancelled else { return }
            let image = Self.render(frame, target: target, layout: layout, job: job)
            guard !job.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, jobs[key] === job else { return }
                jobs[key] = nil
                guard let image else { lastWindow = nil; return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let tile = tiles[key] ?? CALayer()
                tile.frame = frame
                tile.contentsScale = target.scale
                tile.contents = image
                if tile.superlayer == nil { layer?.addSublayer(tile) }
                tiles[key] = tile
                CATransaction.commit()
            }
        }
    }

    fileprivate nonisolated static func render(_ frame: CGRect, target: Target, layout: RichTextLayout,
                                           job: Job) -> CGImage? {
        let scale = target.scale
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: nil, width: Int(ceil(frame.width * scale)), height: Int(ceil(frame.height * scale)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: target.space, bitmapInfo: info) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -frame.minX, y: frame.maxY - target.size.height)
        target.appearance.performAsCurrent {
            layout.draw(in: context, size: target.size, loadedImages: job.images, isCancelled: { job.isCancelled })
        }
        return job.isCancelled ? nil : context.makeImage()
    }
}

/// A speculative bitmap for a fixed layout. Keep it until the row is displayed or leaves the prefetch range.
/// A matching row takes over pending work without waiting for other prefetch tasks.
@MainActor
public final class RichTextPreload {
    fileprivate let layout: RichTextLayout
    fileprivate let target: RichMacDisplay.Target
    private let job = RichMacDisplay.Job(visible: false, images: [:])
    private let bitmap = Bitmap()
    private let render: @Sendable () -> Void

    fileprivate typealias Completion = @MainActor @Sendable (CGImage?) -> Void

    // Publish the image on the worker. A scroll event can bind the row while the main
    // queue is still busy and a separate main-queue publication would arrive too late.
    private final class Bitmap: @unchecked Sendable {
        let lock = NSLock()
        var started = false
        var image: CGImage?
        var waiting: [Completion] = []

        func claim() -> Bool {
            lock.withLock {
                guard !started else { return false }
                started = true
                return true
            }
        }

        func finish(_ image: CGImage?) {
            let callbacks = lock.withLock {
                self.image = image
                if image == nil { started = false }
                defer { waiting = [] }
                return waiting
            }
            if !callbacks.isEmpty {
                DispatchQueue.main.async { callbacks.forEach { $0(image) } }
            }
        }
    }

    public var isReady: Bool { bitmap.lock.withLock { bitmap.image != nil } }

    public init?(layout: RichTextLayout, size: CGSize, in reference: NSView) {
        guard size.width > 0, size.height > 0, !RichMacDisplay.needsTiles(size),
              !layout.textRunBoxes.isEmpty, layout.imageRunBoxes.isEmpty, layout.attachmentRunBoxes.isEmpty else { return nil }
        self.layout = layout
        target = RichMacDisplay.target(for: reference, layout: layout, size: size)
        render = { [weak bitmap, weak job, weak layout, target] in
            guard let job, let layout, let bitmap, bitmap.claim(), !job.isCancelled else { return }
            let result = RichMacDisplay.render(CGRect(origin: .zero, size: size), target: target, layout: layout, job: job)
            if !job.isCancelled { bitmap.finish(result) }
        }
        RichDisplayWorker.shared.async(priority: .prefetch, render)
    }

    fileprivate func display(_ completion: @escaping Completion) -> CGImage? {
        bitmap.lock.withLock {
            if let image = bitmap.image { return image }
            bitmap.waiting.append(completion)
            // Only the first waiting view needs to promote the speculative request.
            // Either queue may claim it, and an already-running render is reused.
            if !bitmap.started, bitmap.waiting.count == 1 { RichMacDisplay.enqueueBitmap(render) }
            return nil
        }
    }

    public func matches(_ layout: RichTextLayout, size: CGSize, in reference: NSView) -> Bool {
        self.layout === layout && target == RichMacDisplay.target(for: reference, layout: layout, size: size)
    }

    deinit { job.cancel() }
}
#endif
