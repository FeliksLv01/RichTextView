#if os(macOS)
import AppKit

@MainActor
public class RichInteractionView: NSView, NSMenuItemValidation {
    public internal(set) var textLayout: RichTextLayout? {
        didSet {
            guard oldValue !== textLayout else { return }
            press = nil
            if managesCursorRects { window?.invalidateCursorRects(for: self) }
            if let previous = currentSelection,
               oldValue?.rootElementID == textLayout?.rootElementID,
               let next = textLayout?.selection(in: previous.globalRange),
               next.value == previous {
                highlightRects = next.rects
                selectionHighlightsDidChange()
            } else {
                clearSelection()
            }
        }
    }

    public weak var interactionDelegate: RichTextViewInteractionDelegate?
    public var actionEventHandler: ((RichTextView, RichActionEvent) -> Void)?
    public var actionHandler: ((RichTextView, String) -> Void)?
    public var selectionHandler: ((RichSelection?) -> Void)?
    public var selectionMenuActions: ((RichSelection) -> [RichSelectionMenuAction])?
    public private(set) var currentSelection: RichSelection?
    public var initialSelectionPolicy: RichInitialSelectionPolicy = .word
    /// Set to false when an enclosing scroll container manages cursor updates to avoid per-frame cursor-rect rebuilds.
    public var managesCursorRects = true {
        didSet {
            guard oldValue != managesCursorRects else { return }
            window?.invalidateCursorRects(for: self)
        }
    }
    public var isTextSelectionEnabled = false {
        didSet {
            if !isTextSelectionEnabled { clearSelection() }
            if managesCursorRects { window?.invalidateCursorRects(for: self) }
        }
    }
    /// Disables all copy paths, including code blocks and links, without disabling taps.
    public var isCopyingEnabled = true {
        didSet {
            guard oldValue != isCopyingEnabled else { return }
            if !isCopyingEnabled {
                clearSelection()
                if window?.firstResponder === self { window?.makeFirstResponder(nil) }
            }
            if managesCursorRects { window?.invalidateCursorRects(for: self) }
            (self as? RichTextView)?.updateAttachmentCopyPolicy()
        }
    }
    /// When set, right-click offers a separate action for the whole document.
    public var copyAllMenuTitle: String?
    weak var copyOwner: RichTextView?
    var isCodeContent = false
    private var canSelect: Bool { isTextSelectionEnabled && isCopyingEnabled }

    public var isSelectionEnabled: Bool {
        get { isTextSelectionEnabled }
        set { isTextSelectionEnabled = newValue }
    }

    private struct Press {
        let point: CGPoint
        let anchor: Int?
        let region: RichInteractiveRegion?
        var moved = false
    }

    private var press: Press?
    internal var highlightRects: [CGRect] = []

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { canSelect }

    public override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        clearSelection()
        return true
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        guard managesCursorRects, let layout = textLayout else { return }
        if canSelect {
            for run in layout.textRunBoxes where run.isSelectable {
                addCursorRect(run.frame, cursor: .iBeam)
            }
        }
        for region in layout.interactiveRegions {
            for rect in region.rects { addCursorRect(rect, cursor: .pointingHand) }
        }
    }

    public func cursor(at point: CGPoint) -> NSCursor? {
        guard let layout = textLayout else { return nil }
        if layout.interactiveRegion(at: point) != nil { return .pointingHand }
        if canSelect, layout.textRunBoxes.contains(where: { $0.isSelectable && $0.frame.contains(point) }) {
            return .iBeam
        }
        return nil
    }

    public func action(at point: CGPoint) -> RichAction? { textLayout?.interactiveRegion(at: point)?.action }

    public func actionIdentifier(at point: CGPoint) -> String? { action(at: point)?.legacyIdentifier }

    func handleContentTap(at point: CGPoint) {
        guard let view = self as? RichTextView else { return }
        if let region = textLayout?.interactiveRegion(at: point) {
            activate(region.event(trigger: .tap))
        } else {
            interactionDelegate?.richViewDidTapUnconsumedContent(view)
        }
    }

    func activate(_ event: RichActionEvent, sourceLayout: RichTextLayout? = nil) {
        guard let view = self as? RichTextView else { return }
        if case .copyCode = event.action.kind, !isCopyingEnabled { return }
        if case let .copyCode(nodeID) = event.action.kind,
           let code = (sourceLayout ?? textLayout)?.codeBlockTextByID[nodeID],
           interactionDelegate?.richView(view, copyCode: code, nodeID: nodeID) != true {
            write(code)
        }
        if let actionEventHandler { actionEventHandler(view, event) }
        else if let actionHandler { actionHandler(view, event.action.legacyIdentifier) }
        else { interactionDelegate?.richView(view, didTrigger: event) }
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if canSelect { return true }
        guard let event else { return false }
        return action(at: convert(event.locationInWindow, from: nil)) != nil
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let region = textLayout?.interactiveRegion(at: point)
        guard canSelect || region != nil else { super.mouseDown(with: event); return }
        if canSelect { window?.makeFirstResponder(self) }
        press = nil
        let anchor = textLayout?.insertionIndex(at: point)
        if canSelect && event.clickCount >= 2 {
            selectText(at: point, policy: event.clickCount == 2 ? initialSelectionPolicy : .paragraph)
        } else if canSelect, event.modifierFlags.contains(.shift),
                  let range = currentSelection?.globalRange, let anchor {
            let start = anchor < range.location ? NSMaxRange(range) : range.location
            selectText(in: NSRange(location: min(start, anchor), length: abs(start - anchor)))
            press = Press(point: point, anchor: start, region: nil, moved: true)
        } else {
            clearSelection()
            press = Press(point: point, anchor: anchor, region: region)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let press else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard press.moved || hypot(point.x - press.point.x, point.y - press.point.y) >= 3 else { return }
        self.press?.moved = true
        guard canSelect, let start = press.anchor, let end = textLayout?.insertionIndex(at: point) else { return }
        selectText(in: NSRange(location: min(start, end), length: abs(start - end)))
        autoscroll(with: event)
    }

    public override func mouseUp(with event: NSEvent) {
        defer { press = nil }
        guard let press, !press.moved else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), press.region == textLayout?.interactiveRegion(at: point) else { return }
        handleContentTap(at: point)
    }

    public func clearTextSelection() { clearSelection() }

    public func clearSelection() {
        press = nil
        setSelection(nil)
    }

    public func selectText(at point: CGPoint, policy: RichInitialSelectionPolicy) {
        guard canSelect, let layout = textLayout else { return }
        selectText(in: layout.range(at: point, policy: policy) ?? NSRange(location: 0, length: 0))
    }

    public func selectText(in range: NSRange) {
        guard canSelect, range != currentSelection?.globalRange else { return }
        setSelection(textLayout?.selection(in: range))
    }

    private func setSelection(_ next: (value: RichSelection, rects: [CGRect])?) {
        guard next?.value != currentSelection else { return }
        currentSelection = next?.value
        highlightRects = next?.rects ?? []
        selectionHighlightsDidChange()
        selectionHandler?(currentSelection)
        if let view = self as? RichTextView {
            interactionDelegate?.richView(view, selectionDidChange: currentSelection)
        }
    }

    func selectionHighlightsDidChange() {
        needsDisplay = true
    }

    func drawSelection(in context: CGContext) {
        guard !highlightRects.isEmpty else { return }
        context.saveGState()
        context.setFillColor(NSColor.selectedTextBackgroundColor.withAlphaComponent(0.45).cgColor)
        context.fill(highlightRects)
        context.restoreGState()
    }

    public override func selectAll(_ sender: Any?) {
        guard let range = textLayout?.selectableRange else { return }
        selectText(in: range)
    }

    @objc public func copy(_ sender: Any?) {
        guard isCopyingEnabled, let selection = currentSelection else { return }
        copySelection(selection)
    }

    @objc private func copyAllContent(_ sender: NSMenuItem) {
        guard canSelect, let layout = textLayout, let range = layout.selectableRange,
              let selection = layout.selection(in: range)?.value else { return }
        copySelection(selection)
    }

    private func copySelection(_ selection: RichSelection) {
        if let view = self as? RichTextView, interactionDelegate?.richView(view, copy: selection) == true { return }
        write(selection.plainText)
    }

    private func write(_ text: String) {
        guard isCopyingEnabled, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, canSelect,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            switch event.charactersIgnoringModifiers {
            case "a": selectAll(nil); return true
            case "c" where currentSelection != nil: copy(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        if currentSelection != nil { clearSelection() }
        else { super.cancelOperation(sender) }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copy(_:)): return isCopyingEnabled && currentSelection != nil
        case #selector(copyAllContent(_:)): return canSelect && textLayout?.selectableRange != nil
        case #selector(selectAll(_:)): return canSelect && textLayout?.selectableRange != nil
        default: return true
        }
    }

    private static let chineseMenus = Locale.preferredLanguages.first?.hasPrefix("zh") == true

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard isCopyingEnabled else { return nil }
        let owner = copyOwner ?? self
        let point = convert(event.locationInWindow, from: nil)
        let region = textLayout?.interactiveRegion(at: point)
        if canSelect {
            window?.makeFirstResponder(self)
            if !highlightRects.contains(where: { $0.contains(point) }) {
                if owner.copyAllMenuTitle != nil { clearSelection() }
                else { selectText(at: point, policy: initialSelectionPolicy) }
            }
        }
        let menu = NSMenu()
        let chinese = Self.chineseMenus
        func add(_ title: String, _ action: Selector, key: String = "", represented: Any? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.representedObject = represented
            return item
        }
        if let selection = currentSelection {
            _ = add(chinese ? "复制" : "Copy", #selector(copy(_:)), key: "c")
            for action in selectionMenuActions?(selection) ?? [] {
                let item = add(action.title, #selector(customSelectionAction(_:)), represented: action)
                item.image = action.image
            }
        }
        if isCodeContent {
            _ = add(chinese ? "复制代码" : "Copy Code", #selector(copyAllContent(_:)))
        }
        if let title = owner.copyAllMenuTitle, owner.canSelect, owner.textLayout?.selectableRange != nil {
            add(title, #selector(copyAllContent(_:))).target = owner
        }
        if let region {
            switch region.action.kind {
            case .link(let url):
                _ = add(chinese ? "复制链接" : "Copy Link", #selector(copyLink(_:)), represented: url)
            case .copyCode:
                _ = add(chinese ? "复制代码" : "Copy Code", #selector(copyCode(_:)), represented: region)
            default: break
            }
        }
        if canSelect, textLayout?.selectableRange != nil {
            _ = add(chinese ? "全选" : "Select All", #selector(selectAll(_:)), key: "a")
        }
        return menu.items.isEmpty ? super.menu(for: event) : menu
    }

    @objc private func customSelectionAction(_ sender: NSMenuItem) {
        guard isCopyingEnabled else { return }
        (sender.representedObject as? RichSelectionMenuAction)?.perform()
    }

    @objc private func copyLink(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { write(url.absoluteString) }
    }

    @objc private func copyCode(_ sender: NSMenuItem) {
        if let region = sender.representedObject as? RichInteractiveRegion { activate(region.event(trigger: .tap)) }
    }
}

private extension RichRunBox {
    var macSelectionRange: NSRange? {
        if let text = self as? RichTextRunBox, text.isSelectable { return text.globalRange }
        if let image = self as? RichImageRunBox { return image.globalRange }
        if let attachment = self as? RichAttachmentRunBox, !attachment.isInlineOverlay { return attachment.globalRange }
        return nil
    }
}

private extension RichTextLayout {
    var selectableRange: NSRange? {
        runBoxes.compactMap(\.macSelectionRange).filter { $0.length > 0 }.reduce(nil) { result, range in
            result.map { NSUnionRange($0, range) } ?? range
        }
    }

    func range(at point: CGPoint, policy: RichInitialSelectionPolicy) -> NSRange? {
        if case .allContent = policy { return selectableRange }
        if case .paragraph = policy, let range = listItemSelectionRange(at: point) { return range }
        if let hit = textHit(at: point) {
            let range: NSRange?
            switch policy {
            case .word: range = hit.runBox.layout.wordRange(at: hit.localPoint)
            case .paragraph: range = hit.runBox.layout.paragraphRange(at: hit.localPoint)
            default: range = hit.runBox.layout.lineRange(at: hit.localPoint)
            }
            if let range { return NSRange(location: hit.runBox.globalRange.location + range.location, length: range.length) }
        }
        return runBoxes.first { $0.frame.contains(point) && $0.macSelectionRange != nil }?.macSelectionRange
    }

    func insertionIndex(at point: CGPoint) -> Int? {
        let runs = runBoxes.filter { ($0.macSelectionRange?.length ?? 0) > 0 }
        func distance(_ rect: CGRect) -> (CGFloat, CGFloat) {
            (max(0, rect.minY - point.y, point.y - rect.maxY), max(0, rect.minX - point.x, point.x - rect.maxX))
        }
        guard let run = runs.min(by: { distance($0.frame) < distance($1.frame) }),
              let range = run.macSelectionRange else { return nil }
        if point.y < run.frame.minY { return range.location }
        if point.y > run.frame.maxY { return NSMaxRange(range) }
        if let text = run as? RichTextRunBox,
           let offset = text.layout.closestPosition(to: CGPoint(x: point.x - run.frame.minX, y: point.y - run.frame.minY)) {
            return range.location + offset
        }
        return point.x < run.frame.midX ? range.location : NSMaxRange(range)
    }

    func selection(in requested: NSRange) -> (value: RichSelection, rects: [CGRect])? {
        guard requested.location >= 0, requested.length > 0, requested.length <= Int.max - requested.location else { return nil }
        var fragments: [RichSelectionFragment] = []
        var rects: [CGRect] = []
        var lines: [String] = []
        for run in runBoxes {
            guard let range = run.macSelectionRange else { continue }
            let hit = NSIntersectionRange(requested, range)
            guard hit.length > 0 else { continue }
            if let text = run as? RichTextRunBox {
                let string = text.text.string as NSString
                let local = string.rangeOfComposedCharacterSequences(for:
                    NSRange(location: hit.location - range.location, length: hit.length))
                let selected = NSRange(location: local.location + range.location, length: local.length)
                rects += text.layout.selectionRects(for: local).map {
                    $0.offsetBy(dx: run.frame.minX, dy: run.frame.minY)
                }
                var pieces: [RichSelectionFragment] = []
                for segment in text.segments {
                    let part = NSIntersectionRange(selected, segment.globalRange)
                    guard part.length > 0 else { continue }
                    let offset = NSRange(location: part.location - segment.globalRange.location, length: part.length)
                    let source = NSRange(location: part.location - range.location, length: part.length)
                    let copy = part == segment.globalRange ? segment.copyText : nil
                    let image = snapshot?.element(withID: segment.elementID) is RichImageElement
                    pieces.append(.init(elementID: segment.elementID, kind: image ? .image : .text,
                                        utf16Range: offset, globalRange: part, plainText: copy ?? string.substring(with: source)))
                }
                for overlay in attachmentRunBoxes where overlay.isInlineOverlay && NSIntersectionRange(selected, overlay.globalRange).length > 0 {
                    pieces.append(.init(elementID: overlay.id, kind: .attachment,
                                        utf16Range: NSRange(location: 0, length: overlay.globalRange.length),
                                        globalRange: overlay.globalRange, plainText: overlay.element.copyText ?? ""))
                }
                pieces.sort { $0.globalRange.location < $1.globalRange.location }
                fragments += pieces
                lines.append(pieces.map(\.plainText).joined())
            } else {
                let image = run as? RichImageRunBox
                let attachment = run as? RichAttachmentRunBox
                let copy = image?.element.copyText ?? attachment?.element.copyText ?? ""
                rects.append(attachment?.contentFrame ?? run.frame)
                fragments.append(.init(elementID: run.id, kind: image == nil ? .attachment : .image,
                                       utf16Range: NSRange(location: 0, length: range.length),
                                       globalRange: range, plainText: copy))
                lines.append(copy)
            }
        }
        guard let first = fragments.first, let last = fragments.last else { return nil }
        let semantic = RichSemanticRange(
            start: .init(elementID: first.elementID, utf16Offset: first.utf16Range.location),
            end: .init(elementID: last.elementID, utf16Offset: NSMaxRange(last.utf16Range))
        )
        let value = RichSelection(globalRange: NSUnionRange(first.globalRange, last.globalRange),
                                  semanticRange: semantic, fragments: fragments, plainText: lines.joined(separator: "\n"))
        return (value, rects)
    }
}
#endif
