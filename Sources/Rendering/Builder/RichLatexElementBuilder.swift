#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct RichMathRendering: Equatable, Sendable {
    let layoutType: any RichFormulaLayout.Type

    public init(_ layoutType: any RichFormulaLayout.Type) {
        self.layoutType = layoutType
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layoutType == rhs.layoutType
    }
}

public final class RichLatexElementBuilder: RichContentElementBuilding {
    public let nodeType = RichContentNodeType.math
    private struct Key: Hashable {
        let renderer: ObjectIdentifier
        let latex: String
        let pointSize: CGFloat
        let isBlock: Bool
        let color: RichColor
    }
    private let lock = NSLock()
    private var layouts: [Key: any RichFormulaLayout] = [:]
    private var order: [Key] = []

    public init() {}

    public func build(node: RichContentNode, children: [RichElement], context: RichContentRenderContext) -> RichElement? {
        guard let content = node.content(as: RichMathContent.self) else { return nil }
        guard let layoutType = context.configuration.math?.layoutType else {
            return source(content, id: node.id, context: context)
        }
        lock.lock()
        defer { lock.unlock() }
        let key = Key(renderer: ObjectIdentifier(layoutType), latex: content.latex, pointSize: context.configuration.font.pointSize,
                      isBlock: content.isBlock, color: context.configuration.textColor)
        if let layout = layouts[key] {
            return RichLatexElement(id: node.id, latex: key.latex, isBlock: key.isBlock, layout: layout)
        }
        let exact = layoutType.init(latex: key.latex, pointSize: key.pointSize, isBlock: key.isBlock, color: key.color)
        if let layout = exact {
            if order.count == 512 {
                let removed = order.removeFirst()
                layouts.removeValue(forKey: removed)
            }
            order.append(key)
            layouts[key] = layout
            return RichLatexElement(id: node.id, latex: key.latex, isBlock: key.isBlock, layout: layout)
        }
        return source(content, id: node.id, context: context, hide: context.streaming)
    }

    private func source(_ content: RichMathContent, id: String, context: RichContentRenderContext, hide: Bool = false) -> RichTextElement {
        RichTextElement(id: id,
            attributedText: NSAttributedString(string: hide ? "" : content.latex,
                attributes: [.font: context.configuration.font, .foregroundColor: context.configuration.textColor]),
            display: content.isBlock ? .block : .inline)
    }
}
