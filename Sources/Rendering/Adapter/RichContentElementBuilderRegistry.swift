#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct RichContentElementBuilderRegistry {
    let token = UUID()
    private let buildersByType: [RichContentNodeType: any RichContentElementBuilding]

    public init(builders: [any RichContentElementBuilding]) {
        var result: [RichContentNodeType: any RichContentElementBuilding] = [:]
        for builder in builders {
            precondition(result[builder.nodeType] == nil, "Duplicate rich element builder: \(builder.nodeType.rawValue)")
            result[builder.nodeType] = builder
        }
        buildersByType = result
    }

    public func builder(for nodeType: RichContentNodeType) -> (any RichContentElementBuilding)? {
        buildersByType[nodeType]
    }

    var builderInputsSnapshot: [RichContentNodeType: AnyHashable] {
        buildersByType.mapValues(\.erasedInputs)
    }

    public func registering(_ builder: any RichContentElementBuilding) -> Self {
        precondition(buildersByType[builder.nodeType] == nil, "Duplicate rich element builder: \(builder.nodeType.rawValue)")
        return Self(builders: Array(buildersByType.values) + [builder])
    }

    public func replacing(_ builder: any RichContentElementBuilding) -> Self {
        var builders = buildersByType
        precondition(builders.updateValue(builder, forKey: builder.nodeType) != nil, "No rich element builder to replace: \(builder.nodeType.rawValue)")
        return Self(builders: Array(builders.values))
    }
}

public extension RichContentElementBuilderRegistry {
    static var standard: RichContentElementBuilderRegistry {
        RichContentElementBuilderRegistry(builders: [
            RichRootElementBuilder(), RichParagraphElementBuilder(), RichInlineElementBuilder(),
            RichHeadingElementBuilder(),
            RichCodeBlockElementBuilder(),
            RichLatexElementBuilder(),
            RichDividerElementBuilder(),
            RichColumnsElementBuilder(), RichColumnElementBuilder(), RichReferenceElementBuilder(),
            RichNumberedListElementBuilder(), RichBulletedListElementBuilder(), RichBlockQuoteElementBuilder(),
            RichTextElementBuilder(), RichMentionElementBuilder(), RichEmojiElementBuilder(),
            RichImageElementBuilder(), RichLinkElementBuilder(), RichCommandElementBuilder(),
            RichTableElementBuilder(), RichTableHeadElementBuilder(), RichTableBodyElementBuilder(),
            RichTableRowElementBuilder(), RichTableCellElementBuilder()
        ])
    }

    /// Registers a closure-based builder for a custom node type without defining a separate builder type.
    func registering(
        _ nodeType: RichContentNodeType,
        build: @escaping (RichContentNode, [RichElement], RichContentRenderContext) -> RichElement?
    ) -> Self {
        registering(RichClosureElementBuilder(nodeType: nodeType, build: build))
    }

    /// Registers a strongly typed closure-based builder for a custom node type.
    func registering<Content: RichContentNodeContent>(
        _ nodeType: RichContentNodeType,
        content: Content.Type = Content.self,
        build: @escaping (RichContentNode, Content, [RichElement], RichContentRenderContext) -> RichElement?
    ) -> Self {
        registering(RichClosureElementBuilder(nodeType: nodeType) { node, children, context in
            guard let typed = node.content(as: Content.self) else { return nil }
            return build(node, typed, children, context)
        })
    }

    /// Registers a custom ``RichPlatformView``-backed attachment node in a single call.
    func registeringView<Content: RichContentNodeContent, View: RichPlatformView>(
        _ nodeType: RichContentNodeType,
        content: Content.Type = Content.self,
        display: RichElementDisplay = .block,
        verticalAlignment: RichVerticalAlignment = .center,
        padding: RichEdgeInsets = .zero,
        isSelectable: Bool = false,
        copyText: ((Content) -> String?)? = nil,
        accessibilityLabel: ((Content) -> String?)? = nil,
        size: @escaping (Content, RichContentRenderContext) -> CGSize,
        makeView: @escaping @MainActor () -> View,
        updateView: @escaping @MainActor (View, Content) -> Void,
        prepareForReuse: (@MainActor (View) -> Void)? = nil
    ) -> Self {
        registering(nodeType, content: content) { node, typed, _, context in
            let measured = size(typed, context)
            guard measured.width > 0, measured.height > 0 else { return nil }
            let provider = RichClosureAttachmentViewProvider(
                content: typed,
                make: makeView,
                update: updateView,
                reuse: prepareForReuse
            )
            return RichAttachmentElement(
                id: node.id,
                metrics: RichAttachmentMetrics(
                    size: measured,
                    padding: padding,
                    verticalAlignment: verticalAlignment
                ),
                font: display == .inline ? context.configuration.font : nil,
                reuseIdentifier: "custom-view:\(nodeType.rawValue)",
                provider: provider,
                copyText: copyText?(typed),
                accessibilityLabel: accessibilityLabel?(typed),
                isSelectable: isSelectable,
                display: display
            )
        }
    }
}

private struct RichClosureElementBuilder: RichContentElementBuilding {
    let nodeType: RichContentNodeType
    let buildClosure: (RichContentNode, [RichElement], RichContentRenderContext) -> RichElement?

    init(
        nodeType: RichContentNodeType,
        build: @escaping (RichContentNode, [RichElement], RichContentRenderContext) -> RichElement?
    ) {
        self.nodeType = nodeType
        self.buildClosure = build
    }

    func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement? {
        buildClosure(node, children, context)
    }
}

private final class RichClosureAttachmentViewProvider<Content, View: RichPlatformView>: RichAttachmentViewProvider {
    private let content: Content
    private let make: @MainActor () -> View
    private let update: @MainActor (View, Content) -> Void
    private let reuse: (@MainActor (View) -> Void)?

    init(
        content: Content,
        make: @escaping @MainActor () -> View,
        update: @escaping @MainActor (View, Content) -> Void,
        reuse: (@MainActor (View) -> Void)?
    ) {
        self.content = content
        self.make = make
        self.update = update
        self.reuse = reuse
    }

    @MainActor
    func makeView() -> RichPlatformView {
        make()
    }

    @MainActor
    func updateView(_ view: RichPlatformView) {
        guard let typedView = view as? View else { return }
        update(typedView, content)
    }

    @MainActor
    func prepareForReuse(_ view: RichPlatformView) {
        guard let typedView = view as? View else { return }
        reuse?(typedView)
    }
}
