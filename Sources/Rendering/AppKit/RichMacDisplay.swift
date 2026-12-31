#if os(macOS)
import AppKit

/// Owns only this view's pixels. Large documents allocate tiles near the viewport.
@MainActor
final class RichMacDisplay {
    private struct Target: Equatable, Sendable {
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

    private final class Job: @unchecked Sendable {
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
    private nonisolated static let edge: CGFloat = 512
    private static let fallbackSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private var target: Target?
    private var bitmapJob: Job?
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

    func update(view: NSView, layout: RichTextLayout, images: [String: NSImage],
                viewport: CGRect?, dirty: [CGRect]? = nil) {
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
        let screen = view.window?.screen ?? NSScreen.main
        let space = view.window?.colorSpace?.cgColorSpace ?? screen?.colorSpace?.cgColorSpace
        let next = Target(layout: ObjectIdentifier(layout), size: size,
                          scale: view.window?.backingScaleFactor ?? screen?.backingScaleFactor ?? 2,
                          space: space.flatMap { $0.model == .rgb ? $0 : nil } ?? Self.fallbackSpace,
                          appearance: view.effectiveAppearance.name)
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
            CATransaction.commit()
        }
        if !tiled {
            guard changed || dirty != nil || (bitmapJob == nil && layer?.contents == nil) else { return }
            bitmapJob?.cancel()
            let job = Job(visible: true, images: images)
            bitmapJob = job
            let queue = Self.bitmapQueues[Self.nextQueue]
            Self.nextQueue = (Self.nextQueue + 1) % Self.bitmapQueues.count
            queue.async { [weak self, weak job, weak layout] in
                guard let job, let layout, !job.isCancelled else { return }
                let image = Self.render(document, target: next, layout: layout, job: job)
                guard !job.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, bitmapJob === job else { return }
                    bitmapJob = nil
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer?.contents = image
                    CATransaction.commit()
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

    private nonisolated static func render(_ frame: CGRect, target: Target, layout: RichTextLayout,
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
#endif
