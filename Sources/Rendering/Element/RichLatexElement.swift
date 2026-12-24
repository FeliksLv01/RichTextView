import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public final class RichLatexElement: RichTextElement, @unchecked Sendable {
    public let latex: String
    public let isBlock: Bool
    public var size: CGSize { layout.size }
    let layout: any RichFormulaLayout
    private let fittingLock = NSLock()
    private var fitted: (width: CGFloat, element: RichTextElement)?

    init(id: String, latex: String, isBlock: Bool, layout: any RichFormulaLayout) {
        self.latex = latex
        self.isBlock = isBlock
        self.layout = layout
        super.init(id: id, attributedText: RichLatexRun(layout: layout).attributedString,
                   copyText: isBlock ? "$$\(latex)$$" : "\\(\(latex)\\)", display: isBlock ? .block : .inline)
    }

    func fitting(width: CGFloat) -> RichTextElement {
        fittingLock.lock()
        defer { fittingLock.unlock() }
        if let fitted, fitted.width == width { return fitted.element }
        let element = RichTextElement(id: id, attributedText: RichLatexRun(layout: layout, width: width).attributedString,
                                      copyText: copyText, display: .block)
        fitted = (width, element)
        return element
    }
}

public protocol RichFormulaLayout: AnyObject, Sendable {
    init?(latex: String, pointSize: CGFloat, isBlock: Bool, color: RichColor)
    var size: CGSize { get }
    var ascent: CGFloat { get }
    var descent: CGFloat { get }
    func draw(in context: CGContext)
}

final class RichLatexRun: @unchecked Sendable {
    static let attribute = NSAttributedString.Key("io.github.felikslv01.rich-text-view.latex")
    let layout: any RichFormulaLayout
    let width: CGFloat
    let scale: CGFloat
    var ascent: CGFloat { layout.ascent * scale }
    var descent: CGFloat { layout.descent * scale }

    init(layout: any RichFormulaLayout, width: CGFloat? = nil) {
        self.layout = layout
        self.width = width ?? layout.size.width
        scale = min(1, self.width / max(1, layout.size.width))
    }

    var attributedString: NSAttributedString {
        var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1,
            dealloc: { Unmanaged<RichLatexRun>.fromOpaque($0).release() },
            getAscent: { Unmanaged<RichLatexRun>.fromOpaque($0).takeUnretainedValue().ascent },
            getDescent: { Unmanaged<RichLatexRun>.fromOpaque($0).takeUnretainedValue().descent },
            getWidth: { Unmanaged<RichLatexRun>.fromOpaque($0).takeUnretainedValue().width })
        let reference = Unmanaged.passRetained(self).toOpaque()
        guard let delegate = CTRunDelegateCreate(&callbacks, reference) else {
            Unmanaged<RichLatexRun>.fromOpaque(reference).release()
            return NSAttributedString(string: "")
        }
        return NSAttributedString(string: "\u{FFFC}", attributes: [
            kCTRunDelegateAttributeName as NSAttributedString.Key: delegate,
            Self.attribute: self, .foregroundColor: RichColor.clear
        ])
    }

    func draw(in context: CGContext, baseline: CGPoint) {
        context.saveGState()
        context.translateBy(x: baseline.x + (width - layout.size.width * scale) / 2, y: baseline.y)
        context.scaleBy(x: scale, y: scale)
        layout.draw(in: context)
        context.restoreGState()
    }
}
