import RichTextView
import UIKit
import iosMath

extension RichLatexElementBuilder {
    /// Register iosMath before creating a renderer.
    public static func useBuiltIn() {
        register(RichLatexLayout.self)
    }
}

final class RichLatexLayout: RichFormulaLayout, @unchecked Sendable {
    let size: CGSize
    let ascent: CGFloat
    let descent: CGFloat
    private let color: UIColor
    private let display: MTMathListDisplay
    // Serialize drawing of iosMath's mutable display graph; no shared mutation escapes this object.
    private let drawLock = NSLock()

    init?(latex: String, pointSize: CGFloat, isBlock: Bool, color: UIColor) {
        guard let list = MTMathListBuilder.build(from: latex),
              let font = MTFontManager.fontManager.font(withName: MTFontNameLatinModern, size: pointSize) else { return nil }
        self.color = color
        display = MTTypesetter.createLine(for: list, font: font, style: isBlock ? .display : .text)
        ascent = ceil(display.ascent) + 1
        descent = ceil(display.descent) + 1
        size = CGSize(width: ceil(display.width), height: ascent + descent)
    }

    func draw(in context: CGContext) {
        drawLock.lock()
        defer { drawLock.unlock() }
        // iosMath uses UIColor.setStroke()/setFill() for rules and large glyphs.
        context.saveGState()
        UIGraphicsPushContext(context)
        defer {
            UIGraphicsPopContext()
            context.restoreGState()
        }
        let ink = color.resolvedColor(with: .current)
        context.setFillColor(ink.cgColor)
        context.setStrokeColor(ink.cgColor)
        display.textColor = ink
        display.draw(context)
    }
}
