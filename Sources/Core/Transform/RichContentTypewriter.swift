import Foundation

/// Paces parsed content independently of Markdown syntax and network chunk sizes.
/// Use one instance per message. Supply monotonic seconds from the same clock.
public struct RichContentTypewriter {
    public private(set) var visibleUnitCount = 0
    public private(set) var availableUnitCount = 0
    public private(set) var isComplete = false
    public var bufferedUnitCount: Int { availableUnitCount - visibleUnitCount }

    private let projector: RichContentDocumentRevealProjector
    private let unitsPerSecond: Double
    private let maximumStep: Int
    private var document: RichContentDocument?
    private var ends: [Int] = []
    private var final = false
    private var dirty = false
    private var lastTime: TimeInterval?
    private var credit = 0.0
    private var waitingForInput = true

    public init(unitsPerSecond: Double = 50, maximumStep: Int = 4, revealsMathSource: Bool = false) {
        precondition(unitsPerSecond.isFinite && unitsPerSecond > 0 && maximumStep > 0)
        self.unitsPerSecond = unitsPerSecond
        self.maximumStep = maximumStep
        projector = .init(configuration: .init(revealsMathSource: revealsMathSource))
    }

    /// Supply the latest snapshot in order. Only pass a nonzero replaceFrom when
    /// every root child before that offset is unchanged since the last receive.
    public mutating func receive(_ document: RichContentDocument, replaceFrom: Int = 0, isFinal: Bool) {
        let blocks = document.root.children
        precondition(replaceFrom >= 0 && replaceFrom <= min(ends.count, blocks.count))
        ends.removeSubrange(replaceFrom...)
        for block in blocks.dropFirst(replaceFrom) {
            ends.append((ends.last ?? 0) + projector.unitCount(in: block))
        }
        availableUnitCount = ends.last ?? 0
        visibleUnitCount = min(visibleUnitCount, availableUnitCount)
        self.document = document
        final = isFinal
        isComplete = false
        dirty = true
    }

    /// A slow frame may reveal several units. Neither a long suspension nor
    /// waiting for the next input chunk creates an unbounded catch-up burst.
    public mutating func frame(at time: TimeInterval) -> RichContentRevealResult? {
        guard let document, !isComplete, time.isFinite else { return nil }
        if let lastTime {
            credit += max(0, time - lastTime) * unitsPerSecond
        } else {
            credit = 1
        }
        lastTime = max(lastTime ?? time, time)
        // Preserve fractional progress between tiny packets, but discard time
        // spent waiting when a complete character could already have been shown.
        if waitingForInput && credit >= 2 { credit = 1 }
        let count = Int(min(Double(min(bufferedUnitCount, maximumStep)), credit + 1e-9))
        guard count > 0 || (dirty && bufferedUnitCount == 0) else { return nil }
        visibleUnitCount += count
        dirty = false
        waitingForInput = bufferedUnitCount == 0
        credit = max(0, credit - Double(count))
        if credit >= 1 { credit = 0 }
        isComplete = final && bufferedUnitCount == 0

        let visible: RichContentDocument
        if bufferedUnitCount == 0 {
            visible = document
        } else {
            // Retain whole blocks and project only the block at the reveal boundary.
            let blocks = document.root.children
            let index = ends.firstIndex { $0 > visibleUnitCount }!
            var prefix = Array(blocks.prefix(index))
            var remaining = visibleUnitCount - (index == 0 ? 0 : ends[index - 1])
            if remaining > 0, let partial = projector.project(blocks[index], remaining: &remaining) {
                prefix.append(partial)
            }
            let root = document.root
            visible = RichContentDocument(root: RichContentNode(id: root.id, type: root.type,
                content: root.content, children: prefix, action: root.action))
        }
        return RichContentRevealResult(document: visible, visibleUnitCount: visibleUnitCount,
                                       totalUnitCount: availableUnitCount)
    }
}
