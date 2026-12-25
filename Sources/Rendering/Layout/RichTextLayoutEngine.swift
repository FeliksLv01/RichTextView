#if os(macOS)
import AppKit
#else
import UIKit
#endif

public final class RichTextLayoutEngine: @unchecked Sendable {
    public static let shared = RichTextLayoutEngine(cacheCapacity: 128)

    private struct Slot: Hashable {
        let rootID: String
        let id: String
        let width: CGFloat
    }

    private struct CachedTextLayout {
        var text: NSAttributedString { layout.attributedText }
        let layout: RichCoreTextLayout
        var estimatedCost: Int { 4_096 + text.length * 2 + layout.lines.count * 512 }
        let signature: Int
        let maximumNumberOfLines: Int
        let lineBreakMode: NSLineBreakMode
        var lastAccess: UInt64
        // Never extend the lifetime of a document or its interactive regions.
        weak var block: RichContainerElement?
        weak var run: RichTextRunBox?
    }

    private struct LocalSegment {
        let elementID: String
        let range: NSRange
        let copyText: String?
        let action: RichAction?
    }

    private struct InlineContent {
        let id: String
        let isCacheable: Bool
        let isSelectable: Bool
        let text: NSAttributedString
        let textWithActions: NSAttributedString?
        let segments: [LocalSegment]
        let attachments: [LocalInlineAttachment]
        let signature: Int
        let maximumNumberOfLines: Int
        let lineBreakMode: NSLineBreakMode
    }

    private struct LocalInlineAttachment {
        let element: RichAttachmentElement
        let range: NSRange
    }

    private let lock = NSLock()
    private let cacheCapacity: Int
    private let costLimit: Int
    private var cachedCost = 0
    private var slots: [Slot: CachedTextLayout] = [:]
    private var access: UInt64 = 0
    private var cacheObservers: [NSObjectProtocol] = []

    public init(cacheCapacity: Int = 128) {
        self.cacheCapacity = max(1, cacheCapacity)
        let bytesPerEntry = 16 * 1_024
        costLimit = min(self.cacheCapacity, Int.max / bytesPerEntry) * bytesPerEntry
        cacheObservers = RichPlatform.cacheNotifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.removeAllCachedLayouts()
            }
        }
    }

    deinit {
        cacheObservers.forEach(NotificationCenter.default.removeObserver)
    }

    var cachedLayoutCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return slots.count
    }

    // Only asynchronous requests are interruptible. Synchronous callers always get a complete layout.
    @TaskLocal private static var interruptible = false
    static var shouldCancel: Bool { interruptible && Task.isCancelled }

    func layoutUnlessCancelled(snapshot: RichElementSnapshot, constrainedTo size: CGSize) async -> RichTextLayout? {
        guard !Task.isCancelled else { return nil }
        return Self.$interruptible.withValue(true) {
            let result = layout(snapshot: snapshot, constrainedTo: size)
            return Task.isCancelled ? nil : result
        }
    }

    public func layout(
        snapshot: RichElementSnapshot,
        constrainedTo constrainedSize: CGSize
    ) -> RichTextLayout {
        layout(snapshot: snapshot, constrainedTo: constrainedSize, cachesLayouts: true)
    }

    func layout(
        snapshot: RichElementSnapshot,
        constrainedTo constrainedSize: CGSize,
        cachesLayouts: Bool
    ) -> RichTextLayout {
        let width = max(0, constrainedSize.width)
        func emptyLayout() -> RichTextLayout {
            RichTextLayout(
                rootElementID: snapshot.root.id,
                constrainedSize: constrainedSize,
                contentSize: .zero,
                runBoxes: [],
                lines: []
            )
        }
        guard width > 0, !Self.shouldCancel else { return emptyLayout() }

        let root = snapshot.root
        var state = LayoutState(rootID: root.id, width: width, cachesLayouts: cachesLayouts)
        layoutContainer(root, state: &state, isRoot: true)
        guard !Self.shouldCancel else { return emptyLayout() }
        state.flushInline(using: self)
        guard !Self.shouldCancel else { return emptyLayout() }

        let height = ceil(state.cursorY)
        return RichTextLayout(
            rootElementID: snapshot.root.id,
            constrainedSize: constrainedSize,
            contentSize: CGSize(width: ceil(state.maximumWidth), height: height),
            runBoxes: state.runBoxes,
            lines: state.lines,
            codeBlockTextByID: state.codeBlockTextByID,
            codeBlockSelectionBoxes: state.codeBlockSelectionBoxes,
            snapshot: snapshot
        )
    }

    public func removeAllCachedLayouts() {
        lock.lock()
        defer { lock.unlock() }
        slots.removeAll()
        cachedCost = 0
    }

    private func layoutContainer(
        _ container: RichContainerElement,
        state: inout LayoutState,
        isRoot: Bool
    ) {
        if let code = container.codeBlockText {
            state.codeBlockTextByID[container.id] = code
        }
        if container.display == .inline {
            state.appendInline(container, using: self)
            return
        }

        if !isRoot, canFlattenAsInline(container, width: state.width), container.contentInsets == .zero,
           container.decoration == nil {
            state.flushInline(using: self)
            let previousSelectable = state.isSelectable
            state.isSelectable = state.isSelectable && container.isTextSelectable
            defer { state.isSelectable = previousSelectable }
            if let run = reusableRun(for: container, state: state) {
                state.append(run)
                state.globalTextLocation += run.globalRange.length + 1
                state.cursorY += max(0, container.spacing)
                return
            }
            let content = makeInlineContent(from: container)
            state.appendTextBlock(content, spacing: container.spacing, using: self, block: container)
            return
        }

        state.flushInline(using: self)
        let previousSelectable = state.isSelectable
        state.isSelectable = state.isSelectable && container.isTextSelectable
        let originalX = state.originX
        let originalWidth = state.width
        let decorationStartY = state.cursorY
        let startRunCount = state.runBoxes.count
        state.cursorY += max(0, container.contentInsets.top)
        state.originX += max(0, container.contentInsets.left)
        state.width = max(0, state.width - max(0, container.contentInsets.left) - max(0, container.contentInsets.right))

        var appendedBlock = false
        for child in container.children {
            if Self.shouldCancel {
                state.isSelectable = previousSelectable
                return
            }
            if child.display == .inline {
                if let latex = child as? RichLatexElement, latex.size.width > state.width {
                    state.flushInline(using: self)
                    layoutBlock(latex, state: &state)
                    appendedBlock = true
                    continue
                }
                state.appendInline(child, using: self)
                continue
            }

            state.flushInline(using: self)
            if appendedBlock, container.spacing > 0 {
                state.cursorY += container.spacing
            }
            layoutBlock(child, state: &state)
            appendedBlock = true
        }
        state.flushInline(using: self)
        state.isSelectable = previousSelectable
        state.cursorY += max(0, container.contentInsets.bottom)
        let decorationEndY = state.cursorY
        state.originX = originalX
        state.width = originalWidth
        appendDecoration(
            for: container,
            x: originalX,
            startY: decorationStartY,
            endY: decorationEndY,
            state: &state
        )
        if let code = container.codeBlockText,
           let selectionBox = makeCodeBlockSelectionBox(
               container: container,
               code: code,
               runs: state.runBoxes[startRunCount...],
               fallbackFrame: CGRect(
                   x: originalX,
                   y: decorationStartY,
                   width: originalWidth,
                   height: max(0, decorationEndY - decorationStartY)
               )
           ) {
            state.codeBlockSelectionBoxes.append(selectionBox)
        }
    }

    private func makeCodeBlockSelectionBox(
        container: RichContainerElement,
        code: String,
        runs: ArraySlice<RichRunBox>,
        fallbackFrame: CGRect
    ) -> RichCodeBlockSelectionBox? {
        var minLocation = Int.max
        var maxLocation = 0
        var providerAttachment: (frame: CGRect, cornerRadius: CGFloat)?
        for run in runs {
            if let text = run as? RichTextRunBox, text.isSelectable, text.globalRange.length > 0 {
                minLocation = min(minLocation, text.globalRange.location)
                maxLocation = max(maxLocation, NSMaxRange(text.globalRange))
            } else if let attachment = run as? RichAttachmentRunBox, attachment.globalRange.length > 0 {
                minLocation = min(minLocation, attachment.globalRange.location)
                maxLocation = max(maxLocation, NSMaxRange(attachment.globalRange))
                if let provider = attachment.element.provider as? RichCodeBlockViewProvider {
                    providerAttachment = (attachment.contentFrame, provider.cornerRadius)
                }
            }
        }
        guard maxLocation > minLocation else { return nil }
        let frame: CGRect
        let cornerRadius: CGFloat
        if let providerAttachment {
            frame = providerAttachment.frame
            cornerRadius = providerAttachment.cornerRadius
        } else {
            frame = fallbackFrame
            switch container.decoration {
            case let .borderedBackground(_, radius, _, _),
                 let .background(_, radius),
                 let .topRoundedBackground(_, radius):
                cornerRadius = radius
            default:
                cornerRadius = 10
            }
        }
        guard !frame.isEmpty else { return nil }
        return RichCodeBlockSelectionBox(
            id: container.id,
            frame: frame,
            cornerRadius: cornerRadius,
            globalRange: NSRange(location: minLocation, length: maxLocation - minLocation),
            copyText: code
        )
    }

    private func appendDecoration(
        for container: RichContainerElement,
        x: CGFloat,
        startY: CGFloat,
        endY: CGFloat,
        state: inout LayoutState
    ) {
        guard let decoration = container.decoration else { return }
        switch decoration {
        case .background, .topRoundedBackground, .borderedBackground:
            let frame = CGRect(x: x, y: startY, width: state.width, height: max(0, endY - startY))
            state.appendDecoration(RichDecorationRunBox(
                id: "\(container.id)-decoration",
                frame: frame,
                decoration: decoration
            ))
        case .verticalGradient:
            assertionFailure("Vertical gradients are laid out by RichVerticalGradientElement")
        case let .leadingRule(_, width):
            let frame = CGRect(x: x, y: startY, width: max(0, width), height: max(0, endY - startY))
            state.appendDecoration(RichDecorationRunBox(
                id: "\(container.id)-decoration",
                frame: frame,
                decoration: decoration
            ))
        case let .listMarker(attributedText, width):
            let markerWidth = max(0, width)
            let textLayout = RichCoreTextLayout(
                attributedText: attributedText,
                constrainedWidth: markerWidth
            )
            let markerX = x + max(0, container.contentInsets.left - markerWidth)
            let frame = CGRect(x: markerX, y: startY, width: markerWidth, height: max(1, endY - startY))
            state.appendDecoration(RichDecorationRunBox(
                id: "\(container.id)-decoration",
                frame: frame,
                decoration: decoration,
                textLayout: textLayout
            ))
        case .horizontalRule:
            assertionFailure("Horizontal rules are laid out by RichDividerElement")
        }
    }

    private func layoutBlock(_ element: RichElement, state: inout LayoutState) {
        if Self.shouldCancel { return }
        switch element {
        case let code as RichCodeBlockElement:
            layoutContainer(code.resolve(width: state.width), state: &state, isRoot: false)
        case let table as RichTableElement:
            if let attachment = table.resolve(width: state.width, engine: self) {
                layoutBlock(attachment, state: &state)
            }
        case let container as RichContainerElement:
            layoutContainer(container, state: &state, isRoot: false)
        case let latex as RichLatexElement:
            let content = makeInlineContent(from: latex.fitting(width: state.width), isCacheable: false)
            state.appendTextBlock(content, spacing: 0, using: self)
        case let text as RichTextElement:
            state.appendTextBlock(makeInlineContent(from: text), spacing: 0, using: self)
        case let image as RichImageElement:
            let size = clampedSize(image.size, maximumWidth: state.width)
            let frame = CGRect(origin: CGPoint(x: state.originX, y: state.cursorY), size: size)
            let globalRange = state.allocateAtomicSelectionRange()
            let runBox = RichImageRunBox(
                element: image,
                frame: frame,
                globalRange: globalRange
            )
            state.append(runBox)
        case let attachment as RichAttachmentElement:
            let occupiedSize = attachment.metrics.occupiedSize
            let occupied = CGSize(
                width: min(max(0, occupiedSize.width), state.width),
                height: max(0, occupiedSize.height)
            )
            let frame = CGRect(origin: CGPoint(x: state.originX, y: state.cursorY), size: occupied)
            let padding = attachment.metrics.padding
            let contentFrame = CGRect(
                x: frame.minX + padding.left,
                y: frame.minY + padding.top,
                width: max(0, min(attachment.metrics.size.width, frame.width - padding.left - padding.right)),
                height: max(0, min(attachment.metrics.size.height, frame.height - padding.top - padding.bottom))
            )
            let globalRange = attachment.isSelectable
                ? state.allocateAtomicSelectionRange()
                : NSRange(location: state.globalTextLocation, length: 0)
            state.append(RichAttachmentRunBox(
                element: attachment,
                frame: frame,
                contentFrame: contentFrame,
                globalRange: globalRange
            ))
        case let gradient as RichVerticalGradientElement:
            let frame = CGRect(
                x: state.originX,
                y: max(0, state.cursorY - gradient.extent),
                width: state.width,
                height: gradient.extent
            )
            state.appendDecoration(RichDecorationRunBox(
                id: gradient.id,
                frame: frame,
                decoration: .verticalGradient(topColor: gradient.topColor, bottomColor: gradient.bottomColor)
            ))
        case let lineBreak as RichBreakElement:
            state.cursorY += max(0, lineBreak.extent)
        case let divider as RichDividerElement:
            let frame = CGRect(
                x: state.originX,
                y: state.cursorY + max(0, (divider.extent - divider.lineHeight) / 2),
                width: state.width,
                height: divider.lineHeight
            )
            state.appendDecoration(RichDecorationRunBox(
                id: divider.id,
                frame: frame,
                decoration: .horizontalRule(color: divider.color)
            ))
            state.cursorY += divider.extent
        default:
            assertionFailure("Unsupported RichElement type: \(type(of: element))")
        }
    }

    private func canFlattenAsInline(_ container: RichContainerElement, width: CGFloat) -> Bool {
        container.children.allSatisfy { child in
            guard child.display == .inline else { return false }
            if let latex = child as? RichLatexElement, latex.size.width > width {
                return false
            }
            if child is RichTextElement || child is RichTextBadgeElement || child is RichImageElement
                || child is RichAttachmentElement {
                return true
            }
            if let nested = child as? RichContainerElement {
                return canFlattenAsInline(nested, width: width)
            }
            return false
        }
    }

    private func makeInlineContent(from element: RichElement, isCacheable: Bool = true) -> InlineContent {
        var builder = InlineBuilder(isCacheable: isCacheable)
        builder.append(element)
        return builder.content(id: element.id)
    }

    private func slot(rootID: String, id: String, width: CGFloat) -> Slot {
        Slot(rootID: rootID, id: id, width: width)
    }

    private func reusableRun(for block: RichContainerElement, state: LayoutState) -> RichTextRunBox? {
        guard state.cachesLayouts else { return nil }
        let key = slot(rootID: state.rootID, id: block.id, width: state.width)
        return lock.withLock {
            guard let entry = slots[key], entry.block === block,
                  let run = entry.run, run.isSelectable == state.isSelectable,
                  run.globalRange.location == state.globalTextLocation,
                  run.frame.origin == CGPoint(x: state.originX, y: state.cursorY) else { return nil }
            access &+= 1
            slots[key]?.lastAccess = access
            return run
        }
    }

    private func remember(_ run: RichTextRunBox, for block: RichContainerElement, rootID: String, width: CGFloat) {
        let key = slot(rootID: rootID, id: block.id, width: width)
        lock.withLock {
            guard slots[key]?.layout === run.layout else { return }
            slots[key]?.block = block
            slots[key]?.run = run
        }
    }

    private func textLayout(for content: InlineContent, rootID: String, width: CGFloat, cachesLayouts: Bool) -> RichCoreTextLayout? {
        let key = cachesLayouts ? slot(rootID: rootID, id: content.id, width: width) : nil
        if let key {
            if !content.isCacheable {
                lock.withLock {
                    if let prior = slots.removeValue(forKey: key) { cachedCost -= prior.estimatedCost }
                }
            } else if let cached = lock.withLock({ slots[key] }),
                      cached.signature == content.signature,
                      cached.maximumNumberOfLines == content.maximumNumberOfLines,
                      cached.lineBreakMode == content.lineBreakMode,
                      cached.text.isEqual(to: content.text) {
                lock.withLock {
                    guard slots[key]?.layout === cached.layout else { return }
                    access &+= 1
                    slots[key]?.lastAccess = access
                }
                return cached.layout
            }
        }

        guard !Self.shouldCancel, let layout = RichCoreTextLayout(
            attributedText: content.text,
            constrainedWidth: width,
            maximumNumberOfLines: content.maximumNumberOfLines,
            lineBreakMode: content.lineBreakMode
        ) else { return nil }
        guard let key, content.isCacheable, !Self.shouldCancel else { return layout }
        lock.lock()
        defer { lock.unlock() }
        // Another layout may have populated this slot while CoreText was running.
        if let prior = slots.removeValue(forKey: key) { cachedCost -= prior.estimatedCost }
        access &+= 1
        let cached = CachedTextLayout(
            layout: layout,
            signature: content.signature,
            maximumNumberOfLines: content.maximumNumberOfLines,
            lineBreakMode: content.lineBreakMode,
            lastAccess: access
        )
        guard cached.estimatedCost <= costLimit else { return layout }
        while slots.count >= cacheCapacity || cachedCost > costLimit - cached.estimatedCost {
            guard let oldest = slots.min(by: { $0.value.lastAccess < $1.value.lastAccess }) else { break }
            cachedCost -= oldest.value.estimatedCost
            slots.removeValue(forKey: oldest.key)
        }
        slots[key] = cached
        cachedCost += cached.estimatedCost
        return layout
    }

    private func clampedSize(_ size: CGSize, maximumWidth: CGFloat) -> CGSize {
        guard size.width > maximumWidth, size.width > 0 else {
            return CGSize(width: max(0, size.width), height: max(0, size.height))
        }
        let scale = maximumWidth / size.width
        return CGSize(width: maximumWidth, height: max(0, size.height * scale))
    }

    private struct InlineBuilder {
        private var text = NSMutableAttributedString()
        private var segments: [LocalSegment] = []
        private var attachments: [LocalInlineAttachment] = []
        private var hasher = Hasher()
        private var maximumNumberOfLines = 0
        private var lineBreakMode: NSLineBreakMode = .byWordWrapping
        private var isCacheable: Bool
        private var isSelectable = true

        init(isCacheable: Bool = true) {
            self.isCacheable = isCacheable
        }

        mutating func append(_ element: RichElement) {
            if RichTextLayoutEngine.shouldCancel { return }
            if !element.isTextSelectable { isSelectable = false }
            let action = (element as? RichActionElement)?.action
            switch element {
            case let badge as RichTextBadgeElement:
                let attachment = RichInlineRunFactory.textBadge(
                    attributedText: badge.attributedText,
                    contentInsets: badge.contentInsets,
                    outerInsets: badge.outerInsets,
                    cornerRadius: badge.cornerRadius,
                    borderColor: badge.borderColor,
                    borderWidth: badge.borderWidth,
                    baselineOffset: badge.baselineOffset
                )
                let range = NSRange(location: text.length, length: attachment.length)
                text.append(attachment)
                segments.append(LocalSegment(
                    elementID: badge.id,
                    range: range,
                    copyText: badge.copyText,
                    action: action
                ))
                hasher.combine(badge.attributedText.hash)
                hasher.combine(badge.contentInsets.top)
                hasher.combine(badge.contentInsets.left)
                hasher.combine(badge.contentInsets.bottom)
                hasher.combine(badge.contentInsets.right)
                hasher.combine(badge.outerInsets.top)
                hasher.combine(badge.outerInsets.left)
                hasher.combine(badge.outerInsets.bottom)
                hasher.combine(badge.outerInsets.right)
                hasher.combine(badge.cornerRadius)
                hasher.combine(badge.borderColor?.hash ?? 0)
                hasher.combine(badge.borderWidth)
                hasher.combine(badge.baselineOffset)
            case let textElement as RichTextElement:
                if textElement is RichLatexElement { isCacheable = false }
                let attributedText = textElement.attributedText
                let range = NSRange(location: text.length, length: attributedText.length)
                text.append(attributedText)
                segments.append(LocalSegment(
                    elementID: textElement.id,
                    range: range,
                    copyText: textElement.copyText,
                    action: action
                ))
                hasher.combine(attributedText.length)
                if textElement.maximumNumberOfLines > 0 {
                    maximumNumberOfLines = maximumNumberOfLines == 0
                        ? textElement.maximumNumberOfLines
                        : min(maximumNumberOfLines, textElement.maximumNumberOfLines)
                }
                if textElement.lineBreakMode != .byWordWrapping {
                    lineBreakMode = textElement.lineBreakMode
                }
                hasher.combine(textElement.maximumNumberOfLines)
                hasher.combine(textElement.lineBreakMode.rawValue)
            case let imageElement as RichImageElement:
                if imageElement.source.image != nil { isCacheable = false }
                let attachment = RichInlineRunFactory.image(
                    identifier: imageElement.source.identifier,
                    image: imageElement.source.image,
                    size: imageElement.size,
                    contentInsets: imageElement.contentInsets,
                    font: imageElement.font,
                    contentMode: imageElement.contentMode,
                    tintColor: imageElement.tintColor
                )
                let range = NSRange(location: text.length, length: attachment.length)
                text.append(attachment)
                segments.append(LocalSegment(
                    elementID: imageElement.id,
                    range: range,
                    copyText: imageElement.copyText,
                    action: action
                ))
                hasher.combine(imageElement.source.identifier)
                hasher.combine(imageElement.size.width)
                hasher.combine(imageElement.size.height)
                hasher.combine(imageElement.tintColor?.hash ?? 0)
            case let attachmentElement as RichAttachmentElement:
                let attachment = RichInlineRunFactory.viewAttachment(
                    metrics: attachmentElement.metrics,
                    font: attachmentElement.font
                        ?? RichFont.systemFont(ofSize: RichFont.systemFontSize)
                )
                let range = NSRange(
                    location: text.length,
                    length: attachment.length
                )
                text.append(attachment)
                attachments.append(LocalInlineAttachment(
                    element: attachmentElement,
                    range: range
                ))
                let metrics = attachmentElement.metrics
                hasher.combine(metrics.size.width)
                hasher.combine(metrics.size.height)
                hasher.combine(metrics.padding.top)
                hasher.combine(metrics.padding.left)
                hasher.combine(metrics.padding.bottom)
                hasher.combine(metrics.padding.right)
            case let container as RichContainerElement:
                for child in container.children {
                    if RichTextLayoutEngine.shouldCancel { return }
                    append(child)
                }
            default:
                assertionFailure("Only inline text and image elements may be flattened")
            }
        }

        mutating func content(id: String) -> InlineContent {
            // Action-only edits reuse Core Text geometry. Keep the original attributes on the run box.
            let range = NSRange(location: 0, length: text.length)
            var drawingText: NSMutableAttributedString?
            for key in [NSAttributedString.Key.richAction, .link] {
                text.enumerateAttribute(key, in: range, options: .longestEffectiveRangeNotRequired) { value, _, stop in
                    guard value != nil else { return }
                    let copy = drawingText ?? NSMutableAttributedString(attributedString: text)
                    copy.removeAttribute(key, range: range)
                    drawingText = copy
                    stop.pointee = true
                }
            }
            return InlineContent(
                id: id,
                isCacheable: isCacheable,
                isSelectable: isSelectable,
                // The builder is finished. Only a cache miss needs an immutable copy,
                // which RichCoreTextLayout takes before the text escapes into the cache.
                text: drawingText ?? text,
                textWithActions: drawingText == nil ? nil : NSAttributedString(attributedString: text),
                segments: segments,
                attachments: attachments,
                signature: hasher.finalize(),
                maximumNumberOfLines: maximumNumberOfLines,
                lineBreakMode: lineBreakMode
            )
        }
    }

    private struct LayoutState {
        let rootID: String
        let cachesLayouts: Bool
        var originX: CGFloat = 0
        var width: CGFloat
        var cursorY: CGFloat = 0
        var maximumWidth: CGFloat = 0
        var codeBlockTextByID: [String: String] = [:]
        var codeBlockSelectionBoxes: [RichCodeBlockSelectionBox] = []
        var globalTextLocation = 0
        var isSelectable = true
        var runBoxes: [RichRunBox] = []
        var lines: [RichLineBox] = []
        private var inlineElements: [RichElement] = []

        init(rootID: String, width: CGFloat, cachesLayouts: Bool) {
            self.rootID = rootID
            self.width = width
            self.cachesLayouts = cachesLayouts
        }

        mutating func appendInline(_ element: RichElement, using engine: RichTextLayoutEngine) {
            inlineElements.append(element)
        }

        mutating func flushInline(using engine: RichTextLayoutEngine) {
            guard !RichTextLayoutEngine.shouldCancel, let first = inlineElements.first else { return }
            var builder = InlineBuilder()
            inlineElements.forEach { builder.append($0) }
            appendTextBlock(builder.content(id: first.id), spacing: 0, using: engine)
            inlineElements.removeAll(keepingCapacity: true)
        }

        mutating func appendTextBlock(
            _ content: InlineContent,
            spacing: CGFloat,
            using engine: RichTextLayoutEngine,
            block: RichContainerElement? = nil
        ) {
            guard content.text.length > 0,
                  let layout = engine.textLayout(for: content, rootID: rootID, width: width, cachesLayouts: cachesLayouts) else { return }
            let frame = CGRect(origin: CGPoint(x: originX, y: cursorY), size: layout.size)
            let textLocation = globalTextLocation
            let globalRange = NSRange(
                location: textLocation,
                length: layout.attributedText.length
            )
            let segments = content.segments.map { segment in
                RichTextSegment(
                    elementID: segment.elementID,
                    range: segment.range,
                    globalRange: NSRange(
                        location: textLocation + segment.range.location,
                        length: segment.range.length
                    ),
                    copyText: segment.copyText,
                    action: segment.action
                )
            }
            let runBox = RichTextRunBox(
                id: content.id,
                frame: frame,
                text: content.textWithActions ?? layout.attributedText,
                layout: layout,
                segments: segments,
                globalRange: globalRange,
                isSelectable: isSelectable && content.isSelectable
            )
            append(runBox)
            if let block, cachesLayouts, content.isCacheable, content.attachments.isEmpty, !RichTextLayoutEngine.shouldCancel {
                engine.remember(runBox, for: block, rootID: rootID, width: width)
            }
            for attachment in content.attachments {
                guard let localFrame = layout.inlineRunRect(
                    at: attachment.range.location
                ) else { continue }
                let attachmentFrame = localFrame.offsetBy(
                    dx: frame.minX,
                    dy: frame.minY
                )
                let padding = attachment.element.metrics.padding
                let contentFrame = attachmentFrame.inset(by: padding)
                let attachmentGlobalRange = attachment.element.isSelectable
                    ? NSRange(
                        location: textLocation + attachment.range.location,
                        length: attachment.range.length
                    )
                    : NSRange(
                        location: textLocation + attachment.range.location,
                        length: 0
                    )
                let overlayBox = RichAttachmentRunBox(
                    element: attachment.element,
                    frame: attachmentFrame,
                    contentFrame: contentFrame,
                    globalRange: attachmentGlobalRange
                )
                overlayBox.isInlineOverlay = true
                appendOverlay(overlayBox)
            }
            globalTextLocation += layout.attributedText.length + 1
            if spacing > 0 { cursorY += spacing }
        }

        mutating func append(_ runBox: RichRunBox) {
            runBoxes.append(runBox)
            lines.append(RichLineBox(frame: runBox.frame, runBoxIDs: [runBox.id]))
            cursorY = runBox.frame.maxY
            maximumWidth = max(maximumWidth, runBox.frame.maxX)
        }

        mutating func appendDecoration(_ runBox: RichDecorationRunBox) {
            runBoxes.append(runBox)
            maximumWidth = max(maximumWidth, runBox.frame.maxX)
        }

        mutating func appendOverlay(_ runBox: RichRunBox) {
            runBoxes.append(runBox)
            maximumWidth = max(maximumWidth, runBox.frame.maxX)
        }

        mutating func allocateAtomicSelectionRange() -> NSRange {
            let range = NSRange(location: globalTextLocation, length: 1)
            globalTextLocation += 2
            return range
        }
    }
}

extension RichTextLayoutEngine {
    /// One serial session per document. Reuses only identical, immutable top-level blocks.
    public final class IncrementalSession {
        private struct Boundary {
            let runs: Int
            let lines: Int
            let codeBlocks: Int
            let y: CGFloat
            let maximumWidth: CGFloat
            let textLocation: Int
            let code: [String: String]
        }

        private let engine: RichTextLayoutEngine
        private var previous: RichTextLayout?
        private var traits: RichAppearance?
        private var boundaries: [Boundary] = []

        public init(engine: RichTextLayoutEngine = .shared) {
            self.engine = engine
        }

        public func reset() {
            previous = nil
            boundaries.removeAll()
            traits = nil
        }

        public func layout(snapshot: RichElementSnapshot, constrainedTo size: CGSize) -> RichTextLayout {
            layout(snapshot: snapshot, constrainedTo: size, traits: RichAppearance.richCurrent)
        }

        package func layout(snapshot: RichElementSnapshot, constrainedTo size: CGSize, traits: RichAppearance?) -> RichTextLayout {
            let root = snapshot.root
            // Adjacent inline elements share a line. Only resume at independent block boundaries.
            guard let traits, size.width > 0, root.display == .block, root.contentInsets == .zero,
                  root.decoration == nil, root.codeBlockText == nil,
                  root.children.allSatisfy({ $0.display == .block }) else {
                reset()
                return engine.layout(snapshot: snapshot, constrainedTo: size)
            }
            var state = LayoutState(rootID: root.id, width: size.width, cachesLayouts: true)
            var start = 0
            var code: [String: String] = [:]
            if let previous, let old = previous.snapshot?.root, old.id == root.id,
               previous.constrainedSize == size, old.spacing == root.spacing, self.traits == traits {
                for (a, b) in zip(old.children, root.children) {
                    guard a === b else { break }
                    code.merge(boundaries[start].code) { _, new in new }
                    start += 1
                }
                if start > 0 {
                    let boundary = boundaries[start - 1]
                    state.runBoxes = Array(previous.runBoxes.prefix(boundary.runs))
                    state.lines = Array(previous.lines.prefix(boundary.lines))
                    state.codeBlockSelectionBoxes = Array(previous.codeBlockSelectionBoxes.prefix(boundary.codeBlocks))
                    state.cursorY = boundary.y
                    state.maximumWidth = boundary.maximumWidth
                    state.globalTextLocation = boundary.textLocation
                }
            }
            boundaries.removeSubrange(start...)
            for child in root.children.dropFirst(start) {
                if !boundaries.isEmpty { state.cursorY += max(0, root.spacing) }
                engine.layoutBlock(child, state: &state)
                state.flushInline(using: engine)
                boundaries.append(Boundary(runs: state.runBoxes.count, lines: state.lines.count,
                    codeBlocks: state.codeBlockSelectionBoxes.count,
                    y: state.cursorY, maximumWidth: state.maximumWidth,
                    textLocation: state.globalTextLocation, code: state.codeBlockTextByID))
                code.merge(state.codeBlockTextByID) { _, new in new }
                state.codeBlockTextByID = [:]
            }
            let result = RichTextLayout(rootElementID: root.id, constrainedSize: size,
                contentSize: CGSize(width: ceil(state.maximumWidth), height: ceil(state.cursorY)),
                runBoxes: state.runBoxes, lines: state.lines, codeBlockTextByID: code,
                codeBlockSelectionBoxes: state.codeBlockSelectionBoxes, snapshot: snapshot)
            previous = result
            self.traits = traits
            return result
        }
    }
}
