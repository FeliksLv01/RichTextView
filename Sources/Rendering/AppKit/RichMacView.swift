#if os(macOS)
import AppKit

@MainActor
public final class RichTextView: RichInteractionView {
    public typealias Configuration = RichTextViewConfiguration

    private let engine: RichTextLayoutEngine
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
    private var viewport: CGRect?

    public var currentLayout: RichTextLayout? { textLayout }
    public private(set) var currentSnapshot: RichElementSnapshot?
    public var configuration: Configuration { didSet { if document != nil { invalidateContent() } } }
    public var laysOutAsynchronously = false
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
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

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
    }

    private func display(_ layout: RichTextLayout) {
        guard textLayout !== layout else { return }
        pending = nil
        resetImages()
        textLayout = layout
        setAccessibilityValue(layout.textRunBoxes.map(\.text.string).joined(separator: "\n"))
        updateAttachments()
        loadImages()
        invalidateIntrinsicContentSize()
        needsDisplay = true
        didDisplay?()
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let textLayout else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        textLayout.draw(in: ctx, size: bounds.size, loadedImages: images)
        ctx.restoreGState()
        drawSelection(in: ctx)
    }

    public func updateVisibleRect(_ rect: CGRect?) {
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
        let boxes = (textLayout?.attachmentRunBoxes ?? []).filter { box in viewport?.intersects(box.frame) ?? true }
        let ids = Set(boxes.map(\.id))
        for id in mounted.keys where !ids.contains(id) { removeAttachment(id) }
        for box in boxes {
            let item = box.element
            if let old = mounted[item.id], old.0 !== item { removeAttachment(item.id) }
            let child: NSView
            if let existing = mounted[item.id] {
                child = existing.1
            } else {
                child = item.provider.makeView()
                item.provider.updateView(child)
                addSubview(child)
                mounted[item.id] = (item, child)
                configureCopyPolicy(on: child)
                if let table = child as? RichTableView {
                    for (id, image) in images { table.setImage(image, for: id) }
                }
            }
            child.frame = box.contentFrame.integral
        }
    }

    private func removeAttachment(_ id: String) {
        if let (item, view) = mounted.removeValue(forKey: id) {
            item.provider.prepareForReuse(view)
            view.removeFromSuperview()
        }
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
        for (_, view) in mounted.values { (view as? RichTableView)?.setImage(image, for: identifier) }
        needsDisplay = true
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        pending?.cancel()
        pending = nil
        resetImages()
        for id in mounted.keys { removeAttachment(id) }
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
        needsDisplay = true
    }
}
#endif
