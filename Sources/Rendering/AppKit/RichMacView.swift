#if os(macOS)
import AppKit
import QuartzCore

private final class MacRenderToken: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    func next() -> UInt64 {
        lock.withLock {
            value &+= 1
            return value
        }
    }

    func isCancelled(_ generation: UInt64) -> Bool {
        lock.withLock { value != generation }
    }
}

private enum MacDisplayQueue {
    static let shared = DispatchQueue(label: "com.richtextview.macos.display", qos: .userInteractive)
    static let fallbackColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
}

private struct MacRenderKey: Equatable {
    let layoutID: ObjectIdentifier
    let size: CGSize
    let scale: CGFloat
    let colorSpace: CGColorSpace
    let imageRevision: Int
    let appearance: NSAppearance.Name
}

@MainActor
public final class RichTextView: RichInteractionView {
    public typealias Configuration = RichTextViewConfiguration
    private static let maxAsyncDimension: CGFloat = 2048

    private let engine: RichTextLayoutEngine
    private let renderToken = MacRenderToken()
    private var contentLayer: CALayer?
    private var selectionLayer: CAShapeLayer?
    private var renderedKey: MacRenderKey?
    private var imageRevision = 0
    private var renderer = RichContentRenderer()
    private var document: RichContentDocument?
    private var overrideConfiguration: Configuration?
    private var resolver: (any RichContentPresentationResolving)?
    private var source: NSAttributedString?
    private var measuredWidth: CGFloat?
    private var fixed = false
    private var pending: Task<Void, Never>?
    private var images: [String: NSImage] = [:]
    private var loads: [String: RichImageLoadTask] = [:]
    private var imageGeneration = 0
    private var mounted: [String: (RichAttachmentElement, NSView)] = [:]
    // Keep only cleared views on this host. Different provider types can share a reuse identifier.
    private struct SpareAttachment {
        let identifier: String
        let providerType: ObjectIdentifier
        let view: NSView
    }
    private var spares: [SpareAttachment] = []
    static let spareAttachmentLimit = 4
    private var viewport: CGRect?

    public var currentLayout: RichTextLayout? { textLayout }
    public private(set) var currentSnapshot: RichElementSnapshot?
    public var configuration: Configuration { didSet { if document != nil { invalidateContent() } } }
    public var laysOutAsynchronously = false
    public var displaysAsynchronously = true {
        didSet {
            guard oldValue != displaysAsynchronously else { return }
            renderedKey = nil
            if displaysAsynchronously {
                scheduleAsyncRender()
            } else {
                _ = renderToken.next()
                contentLayer?.contents = nil
                contentLayer?.isHidden = true
                selectionLayer?.isHidden = true
                needsDisplay = true
            }
        }
    }
    public var animatesStreamingChanges = false
    public var didDisplay: (() -> Void)?
    public var imageLoader: RichImageLoader? { didSet { resetImages(); loadImages() } }
    public var font = NSFont.systemFont(ofSize: NSFont.systemFontSize) { didSet { refreshText() } }
    public var textColor = NSColor.labelColor { didSet { refreshText() } }
    public var numberOfLines = 0 { didSet { refreshText() } }
    public var lineBreakMode: NSLineBreakMode = .byWordWrapping { didSet { refreshText() } }
    public var textAlignment: NSTextAlignment = .natural { didSet { refreshText() } }

    public var text: String? {
        get { source?.string }
        set { attributedText = newValue.map { NSAttributedString(string: $0) } }
    }
    public var attributedText: NSAttributedString? {
        get { source }
        set {
            guard let value = newValue else { prepareForReuse(); return }
            source = value.copy() as? NSAttributedString
            refreshText()
        }
    }

    public init(frame: CGRect = .zero, layoutEngine: RichTextLayoutEngine = .shared,
                imageLoader: RichImageLoader? = nil, configuration: Configuration = .standard) {
        self.engine = layoutEngine
        self.imageLoader = imageLoader
        self.configuration = configuration
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    private var usesAsyncLayer: Bool {
        displaysAsynchronously && bounds.width <= Self.maxAsyncDimension && bounds.height <= Self.maxAsyncDimension
    }

    public override var wantsUpdateLayer: Bool { usesAsyncLayer }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    public func setContent(_ document: RichContentDocument, configuration: Configuration? = nil,
                           resolver: (any RichContentPresentationResolving)? = nil,
                           registry: RichContentElementBuilderRegistry? = nil) {
        source = nil
        self.document = document
        self.resolver = resolver
        self.overrideConfiguration = configuration
        renderer = RichContentRenderer(registry: registry)
        currentSnapshot = nil
        invalidateContent()
    }

    public func setText(_ text: String, actions: [(action: RichAction, range: NSRange)]) {
        setAttributedText(NSAttributedString(string: text), actions: actions)
    }

    public func setAttributedText(_ text: NSAttributedString, actions: [(action: RichAction, range: NSRange)] = []) {
        let value = NSMutableAttributedString(attributedString: text)
        for (action, range) in actions where range.location >= 0 && range.location <= value.length &&
            range.length > 0 && range.length <= value.length - range.location {
            value.addAttribute(.richAction, value: action, range: range)
        }
        attributedText = value
    }

    public func setTextAction(_ identifier: String, range: NSRange) {
        guard let action = RichAction(legacyIdentifier: identifier), let source else { return }
        setAttributedText(source, actions: [(action, range)])
    }

    private func refreshText() {
        guard let source else { return }
        document = nil
        let value = NSMutableAttributedString(attributedString: source)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = textAlignment
        paragraph.lineBreakMode = lineBreakMode
        let defaults: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph]
        for (key, attribute) in defaults {
            source.enumerateAttribute(key, in: NSRange(location: 0, length: source.length)) { old, range, _ in
                if old == nil { value.addAttribute(key, value: attribute, range: range) }
            }
        }
        currentSnapshot = RichElementSnapshot(attributedText: value, numberOfLines: numberOfLines,
                                              lineBreakMode: lineBreakMode)
        invalidateContent()
    }

    public func apply(_ snapshot: RichElementSnapshot) {
        source = nil
        document = nil
        currentSnapshot = snapshot
        invalidateContent()
    }

    public func apply(_ updates: [RichElementUpdate]) {
        if let currentSnapshot { apply(currentSnapshot.applying(updates)) }
    }

    public func apply(_ snapshot: RichElementSnapshot, layout: RichTextLayout) {
        pending?.cancel()
        source = nil
        document = nil
        currentSnapshot = snapshot
        fixed = true
        display(layout)
    }

    public func apply(_ layout: RichTextLayout) {
        pending?.cancel()
        source = nil
        document = nil
        currentSnapshot = layout.snapshot
        fixed = true
        display(layout)
    }

    private func invalidateContent() {
        fixed = false
        measuredWidth = nil
        relayout()
    }

    private func snapshot(at width: CGFloat) -> RichElementSnapshot? {
        guard let document else { return currentSnapshot }
        return renderer.render(document: document, constrainedWidth: width,
                               configuration: overrideConfiguration ?? configuration, resolver: resolver).snapshot
    }

    private func relayout() {
        let width = bounds.width
        guard !fixed, measuredWidth != width else { return }
        pending?.cancel()
        guard width.isFinite, width > 0, let snapshot = snapshot(at: width) else {
            measuredWidth = nil
            pending = nil
            return
        }
        measuredWidth = width
        currentSnapshot = snapshot
        let size = CGSize(width: width, height: .greatestFiniteMagnitude)
        if laysOutAsynchronously {
            pending = Task { [weak self, engine] in
                guard let layout = await engine.layoutUnlessCancelled(snapshot: snapshot, constrainedTo: size),
                      !Task.isCancelled else { return }
                self?.display(layout)
            }
        } else {
            display(engine.layout(snapshot: snapshot, constrainedTo: size))
        }
    }

    public func sizeThatFits(_ size: CGSize) -> CGSize {
        if let textLayout, fixed || textLayout.constrainedSize.width == size.width && measuredWidth == size.width && pending == nil {
            return textLayout.contentSize
        }
        guard size.width > 0, let snapshot = snapshot(at: size.width) else { return .zero }
        return engine.layout(snapshot: snapshot, constrainedTo: size).contentSize
    }

    public override var intrinsicContentSize: NSSize {
        CGSize(width: NSView.noIntrinsicMetric, height: textLayout?.contentSize.height ?? 0)
    }

    public override func layout() {
        super.layout()
        relayout()
        if usesAsyncLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentLayer?.frame = bounds
            selectionLayer?.frame = bounds
            CATransaction.commit()
            scheduleAsyncRender()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, usesAsyncLayer { scheduleAsyncRender() }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if usesAsyncLayer { scheduleAsyncRender() }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if usesAsyncLayer {
            updateSelectionLayer()
            scheduleAsyncRender()
        }
    }

    private func display(_ layout: RichTextLayout) {
        guard textLayout !== layout else { return }
        pending = nil
        resetImages()
        textLayout = layout
        renderedKey = nil
        setAccessibilityValue(layout.textRunBoxes.map(\.text.string).joined(separator: "\n"))
        updateAttachments()
        loadImages()
        invalidateIntrinsicContentSize()
        if usesAsyncLayer {
            scheduleAsyncRender()
        } else {
            _ = renderToken.next()
            contentLayer?.contents = nil
            contentLayer?.isHidden = true
            selectionLayer?.isHidden = true
            needsDisplay = true
        }
        didDisplay?()
    }

    override func selectionHighlightsDidChange() {
        if usesAsyncLayer {
            updateSelectionLayer()
        } else {
            needsDisplay = true
        }
    }

    private func updateSelectionLayer() {
        guard let rootLayer = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if highlightRects.isEmpty {
            selectionLayer?.isHidden = true
            return
        }
        let shape = selectionLayer ?? {
            let s = CAShapeLayer()
            if let contentLayer {
                rootLayer.insertSublayer(s, above: contentLayer)
            } else {
                rootLayer.addSublayer(s)
            }
            selectionLayer = s
            return s
        }()
        let path = CGMutablePath()
        for rect in highlightRects { path.addRect(rect) }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shape.fillColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.45).cgColor
        }
        shape.frame = bounds
        shape.path = path
        shape.isHidden = false
    }

    private func scheduleAsyncRender() {
        guard let layout = textLayout, bounds.width > 0, bounds.height > 0 else {
            _ = renderToken.next()
            renderedKey = nil
            contentLayer?.contents = nil
            return
        }
        let size = bounds.size
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let colorSpace = window?.colorSpace?.cgColorSpace
            ?? NSScreen.main?.colorSpace?.cgColorSpace
            ?? MacDisplayQueue.fallbackColorSpace
        let appearance = effectiveAppearance.name
        let key = MacRenderKey(
            layoutID: ObjectIdentifier(layout),
            size: size,
            scale: scale,
            colorSpace: colorSpace,
            imageRevision: imageRevision,
            appearance: appearance
        )
        if renderedKey == key { return }
        renderedKey = key

        let generation = renderToken.next()
        let token = renderToken
        let loadedImages = images
        MacDisplayQueue.shared.async { [weak self] in
            guard !token.isCancelled(generation) else { return }
            let pixelWidth = max(1, Int(ceil(size.width * scale)))
            let pixelHeight = max(1, Int(ceil(size.height * scale)))
            guard let ctx = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: MacDisplayQueue.bitmapInfo
            ) else { return }
            ctx.scaleBy(x: scale, y: scale)
            let isCancelled: () -> Bool = { token.isCancelled(generation) }
            appearance.performAsCurrent {
                layout.draw(in: ctx, size: size, loadedImages: loadedImages, isCancelled: isCancelled)
            }
            guard !token.isCancelled(generation), let cgImage = ctx.makeImage() else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !token.isCancelled(generation), self.usesAsyncLayer, let rootLayer = self.layer else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let content = self.contentLayer ?? {
                    let c = CALayer()
                    rootLayer.insertSublayer(c, at: 0)
                    self.contentLayer = c
                    return c
                }()
                content.frame = self.bounds
                content.contentsScale = scale
                content.contents = cgImage
                content.isHidden = false
                CATransaction.commit()
            }
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard !usesAsyncLayer, let ctx = NSGraphicsContext.current?.cgContext, let textLayout else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        textLayout.draw(in: ctx, size: bounds.size, loadedImages: images)
        ctx.restoreGState()
        drawSelection(in: ctx)
    }

    public func updateVisibleRect(_ rect: CGRect?) {
        guard viewport != rect else { return }
        viewport = rect
        updateAttachments()
    }

    func updateAttachmentCopyPolicy() {
        for (_, view) in mounted.values { configureCopyPolicy(on: view) }
    }

    private func configureCopyPolicy(on view: NSView) {
        (view as? RichCodeBlockView)?.configureCopyPolicy(owner: self)
        (view as? RichTableView)?.configureCopyPolicy(owner: self)
    }

    private func updateAttachments() {
        guard let boxes = textLayout?.attachmentRunBoxes, !boxes.isEmpty else {
            for id in mounted.keys { recycleAttachment(id) }
            return
        }
        let visible = viewport.map { rect in boxes.filter { rect.intersects($0.frame) } } ?? boxes
        // Retire replaced elements before assigning slots, including changes under the same ID.
        if !mounted.isEmpty {
            var remaining = Set(mounted.keys)
            for box in visible where mounted[box.id]?.0 === box.element { remaining.remove(box.id) }
            for id in remaining { recycleAttachment(id) }
        }
        for box in visible {
            let item = box.element
            let frame = box.contentFrame.integral
            if let (_, view) = mounted[item.id] {
                if view.frame != frame { view.frame = frame }
                continue
            }
            let type = ObjectIdentifier(Swift.type(of: item.provider))
            let index = spares.lastIndex { $0.identifier == item.reuseIdentifier && $0.providerType == type }
            let child = index.map { spares.remove(at: $0).view } ?? item.provider.makeView()
            item.provider.updateView(child)
            if child.frame != frame { child.frame = frame }
            mounted[item.id] = (item, child)
            configureCopyPolicy(on: child)
            if let table = child as? RichTableView {
                for (id, image) in images { table.setImage(image, for: id) }
            }
            if child.superview !== self { addSubview(child) }
            if index != nil { child.isHidden = false }
        }
    }

    private func recycleAttachment(_ id: String) {
        guard let (item, view) = mounted.removeValue(forKey: id) else { return }
        item.provider.prepareForReuse(view)
        guard view.superview === self else { return }
        // A provider may call AppKit prepareForReuse, which resets the hidden flag.
        view.isHidden = true
        if spares.count == Self.spareAttachmentLimit {
            spares.removeFirst().view.removeFromSuperview()
        }
        spares.append(SpareAttachment(identifier: item.reuseIdentifier,
                                      providerType: ObjectIdentifier(Swift.type(of: item.provider)), view: view))
    }

    private func resetImages() {
        imageGeneration &+= 1
        loads.values.forEach { $0.cancel() }
        loads.removeAll()
        images.removeAll()
    }

    private func loadImages() {
        guard let imageLoader, let textLayout else { return }
        for (id, source) in textLayout.remoteImageSources {
            loads[id] = imageLoader.loadImage(for: source) { [weak self, imageGeneration] image in
                guard let self, self.imageGeneration == imageGeneration, let image else { return }
                self.setImage(image, for: id)
            }
        }
    }

    public func setImage(_ image: NSImage, for identifier: String) {
        images[identifier] = image
        imageRevision &+= 1
        for (_, view) in mounted.values { (view as? RichTableView)?.setImage(image, for: identifier) }
        if usesAsyncLayer {
            scheduleAsyncRender()
        } else {
            needsDisplay = true
        }
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        resetContent()
    }

    func resetContent() {
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        _ = renderToken.next()
        renderedKey = nil
        imageRevision = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer?.contents = nil
        layer?.contents = nil
        selectionLayer?.isHidden = true
        CATransaction.commit()
        pending?.cancel()
        pending = nil
        resetImages()
        for id in mounted.keys { recycleAttachment(id) }
        document = nil
        overrideConfiguration = nil
        resolver = nil
        renderer.reset()
        source = nil
        measuredWidth = nil
        fixed = false
        viewport = nil
        currentSnapshot = nil
        textLayout = nil
        setAccessibilityValue(nil)
        invalidateIntrinsicContentSize()
        if !usesAsyncLayer { needsDisplay = true }
    }
}
#endif
