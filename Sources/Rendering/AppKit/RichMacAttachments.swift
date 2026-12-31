#if os(macOS)
import AppKit

private final class HorizontalScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

@MainActor
final class RichTableView: NSView {
    private var cells: [RichTextView] = []
    private var activeCount = 0
    private static let spareCellLimit = 24
    private var imageCells: [String: [RichTextView]] = [:]
    private lazy var scroll: HorizontalScrollView = {
        let view = HorizontalScrollView()
        view.drawsBackground = false
        view.hasHorizontalScroller = true
        view.autohidesScrollers = true
        view.scrollerStyle = .overlay
        view.documentView = canvas
        return view
    }()
    private lazy var canvas = TableCanvas()

    override func layout() {
        super.layout()
        scroll.frame = bounds
    }

    func configureCopyPolicy(owner: RichTextView) {
        for view in cells.prefix(activeCount) {
            view.copyOwner = owner.copyOwner ?? owner
            view.isCopyingEnabled = owner.isCopyingEnabled
        }
    }

    func apply(_ model: RichTableLayoutModel) {
        if activeCount > 0 { resetCells() }
        if scroll.superview == nil { addSubview(scroll) }
        canvas.model = model
        canvas.frame = CGRect(origin: .zero, size: model.contentSize)
        for cell in model.rows.joined() {
            if activeCount == cells.count {
                let view = RichTextView(frame: cell.frame)
                view.isTextSelectionEnabled = true
                view.actionEventHandler = { [weak self] source, event in
                    guard let self, !source.isHiddenOrHasHiddenAncestor, let host = self.superview as? RichTextView else { return }
                    let translated = RichActionEvent(action: event.action, elementID: event.elementID, range: event.range,
                        rects: event.rects.map { source.convert($0, to: host) }, trigger: event.trigger)
                    if let handler = host.actionEventHandler { handler(host, translated) }
                    else if let handler = host.actionHandler { handler(host, event.action.legacyIdentifier) }
                    else { host.interactionDelegate?.richView(host, didTrigger: translated) }
                }
                cells.append(view)
                canvas.addSubview(view)
            }
            let view = cells[activeCount]
            activeCount += 1
            if view.frame != cell.frame { view.frame = cell.frame }
            view.apply(cell.layout)
            for id in cell.layout.remoteImageSources.keys { imageCells[id, default: []].append(view) }
            if view.isHidden { view.isHidden = false }
        }
        canvas.needsDisplay = true
        needsLayout = true
    }

    func setImage(_ image: NSImage, for identifier: String) {
        for view in imageCells[identifier] ?? [] { view.setImage(image, for: identifier) }
    }

    private func resetCells() {
        imageCells.removeAll(keepingCapacity: true)
        for view in cells.prefix(activeCount) {
            view.resetContent()
            view.copyOwner = nil
            view.isCopyingEnabled = false
            view.isHidden = true
        }
        activeCount = 0
        canvas.model = nil
        canvas.scroll(.zero)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        resetCells()
        while cells.count > Self.spareCellLimit { cells.removeLast().removeFromSuperview() }
    }
}

private final class TableCanvas: NSView {
    var model: RichTableLayoutModel?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let model, let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, row) in model.rows.enumerated() {
            for j in row.indices {
                let rect = CGRect(x: model.columnEdges[j], y: model.rowEdges[i],
                                  width: model.columnEdges[j+1] - model.columnEdges[j],
                                  height: model.rowEdges[i+1] - model.rowEdges[i])
                guard dirtyRect.intersects(rect) else { continue }
                if model.headerRows.contains(i) {
                    ctx.setFillColor(model.style.headerBackgroundColor.cgColor)
                    ctx.fill(rect)
                }
                ctx.setStrokeColor(model.style.borderColor.cgColor)
                ctx.stroke(rect, width: model.style.borderWidth)
            }
        }
    }
}

enum RichCodeBlockHeaderView {
    static let height: CGFloat = 30
    static func copyFrame(in bounds: CGRect) -> CGRect {
        CGRect(x: max(bounds.minX, bounds.maxX - 42), y: bounds.minY, width: min(42, bounds.width), height: height)
    }
}

@MainActor
final class RichCodeBlockView: NSView {
    private lazy var code: RichTextView = {
        let view = RichTextView()
        view.isTextSelectionEnabled = true
        view.lineBreakMode = .byClipping
        return view
    }()
    private var fill: NSColor = .clear

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fill.cgColor
        }
    }
    private var insets = RichContainerInsets.zero
    private var header: CGFloat = 0
    private lazy var languageLabel = NSTextField(labelWithString: "")
    private lazy var copyButton: NSButton = {
        let button = NSButton(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")!,
                              target: self, action: #selector(copyCode))
        button.isBordered = false
        return button
    }()
    private lazy var canvas = NSView()
    private lazy var scroll: HorizontalScrollView = {
        let view = HorizontalScrollView()
        view.drawsBackground = false
        view.autohidesScrollers = true
        view.hasHorizontalScroller = true
        view.scrollerStyle = .overlay
        view.documentView = canvas
        return view
    }()

    override var isFlipped: Bool { true }

    func apply(attributedCode: NSAttributedString, language: String?, backgroundColor: NSColor,
               contentInsets: RichContainerInsets, cornerRadius: CGFloat, size: CGSize) {
        if scroll.superview == nil {
            addSubview(scroll)
            addSubview(languageLabel)
            addSubview(copyButton)
            canvas.addSubview(code)
        }
        wantsLayer = true
        fill = backgroundColor
        updateBackground()
        layer?.cornerRadius = cornerRadius
        insets = contentInsets
        languageLabel.stringValue = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        header = languageLabel.stringValue.isEmpty ? 0 : RichCodeBlockHeaderView.height
        copyButton.isHidden = header == 0
        languageLabel.isHidden = header == 0
        canvas.frame = CGRect(origin: .zero, size: size)
        code.frame = CGRect(x: insets.left, y: insets.bottom, width: max(1, size.width - insets.left - insets.right),
                            height: max(1, size.height - insets.top - insets.bottom))
        code.attributedText = attributedCode
        needsLayout = true
    }

    override func layout() {
        super.layout()
        languageLabel.frame = CGRect(x: 10, y: 6, width: max(0, bounds.width - 56), height: 18)
        copyButton.frame = RichCodeBlockHeaderView.copyFrame(in: bounds)
        scroll.frame = CGRect(x: 0, y: header, width: bounds.width, height: max(0, bounds.height - header))
    }

    func configureCopyPolicy(owner: RichTextView) {
        code.isCodeContent = true
        code.copyOwner = owner.copyOwner ?? owner
        code.isCopyingEnabled = owner.isCopyingEnabled
        copyButton.isEnabled = owner.isCopyingEnabled
    }

    @objc private func copyCode() {
        guard !isHiddenOrHasHiddenAncestor, copyButton.isEnabled, let host = superview as? RichTextView else { return }
        host.handleContentTap(at: convert(CGPoint(x: copyButton.frame.midX, y: copyButton.frame.midY), to: host))
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        code.resetContent()
        code.copyOwner = nil
        code.isCopyingEnabled = false
        copyButton.isEnabled = false
        languageLabel.stringValue = ""
        canvas.scroll(.zero)
    }
}
#endif
