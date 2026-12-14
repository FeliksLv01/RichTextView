public struct RichEmptyBuilderInputs: Hashable, Sendable {
    public init() {}
}

public protocol RichContentElementBuilding {
    /// Immutable extra inputs beyond the node and render context; include every external value read by build.
    /// Stateless builders can omit this requirement and inherit ``RichEmptyBuilderInputs``.
    associatedtype Inputs: Hashable = RichEmptyBuilderInputs
    var inputs: Inputs { get }
    var nodeType: RichContentNodeType { get }

    func build(
        node: RichContentNode,
        children: [RichElement],
        context: RichContentRenderContext
    ) -> RichElement?
}

public extension RichContentElementBuilding where Inputs == RichEmptyBuilderInputs {
    var inputs: RichEmptyBuilderInputs { RichEmptyBuilderInputs() }
}

extension RichContentElementBuilding {
    var erasedInputs: AnyHashable { AnyHashable(inputs) }
}
