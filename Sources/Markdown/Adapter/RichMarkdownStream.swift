import Foundation
import MarkdownSyntax
import RichTextView

/// Append-only Markdown conversion using the standard converters. Keep one stream per document.
public struct RichMarkdownStream {
    public struct Update: Sendable {
        public let document: RichContentDocument
        /// First root child to replace in the previous document (not an AST index).
        public let replaceFrom: Int
    }

    private let parser: RichMarkdownParser
    private let documentID: String
    private var stream: MarkdownStream
    private var children: [RichContentNode] = []
    // A converter may emit zero or more nodes for a single block.
    private var offsets = [0]
    private var pendingCode: [Int: MarkdownBlock] = [:]
    private let previews: RichMarkdownPreviews
    private var tail = MarkdownPreviewTail()
    private struct Preview {
        let delta: MarkdownStream.Update
        let document: RichContentDocument
        let start: Int
    }
    private var previous: Preview?

    public init(
        documentID: String = "markdown-stream",
        imageSize: CGSize = RichMarkdownParser.defaultImageSize,
        previews: RichMarkdownPreviews = .all,
        markdownOptions: MarkdownOptions = .standard
    ) {
        self.previews = previews
        self.documentID = documentID
        self.stream = MarkdownStream(options: markdownOptions)
        parser = RichMarkdownParser(imageSize: imageSize)
    }

    public init(
        documentID: String = "markdown-stream",
        imageSize: CGSize = RichMarkdownParser.defaultImageSize,
        previewsImages: Bool,
        markdownOptions: MarkdownOptions = .standard
    ) {
        self.init(documentID: documentID, imageSize: imageSize,
                  previews: previewsImages ? .all : .all.subtracting(.images),
                  markdownOptions: markdownOptions)
    }

    /// Append only new input. The last update always uses the original source.
    public mutating func append(_ text: String, isFinal: Bool = false) -> Update {
        let priorStart = previous?.start ?? Int.max
        if isFinal || previews.isEmpty {
            previous = nil
            let delta = stream.append(tail.drain() + text)
            let result = convert(delta, isFinal: isFinal)
            return Update(document: result.document, replaceFrom: min(priorStart, result.replaceFrom))
        }

        // Only complete source lines enter the persistent parser. A speculative
        // suffix cannot change later reference definitions, paths or fence state.
        var changed = priorStart
        if let lines = tail.append(text) {
            previous = nil
            let delta = stream.append(lines)
            changed = min(changed, convert(delta, isFinal: false).replaceFrom)
            tail.didCommit(delta.blocks.last)
        }
        let delta = tail.preview(from: stream, options: previews)
        // A growing destination often produces identical visible content.
        if let previous, previous.delta.replaceFrom == delta.replaceFrom, previous.delta.blocks == delta.blocks {
            return Update(document: previous.document, replaceFrom: previous.document.root.children.count)
        }
        let update = previewUpdate(for: delta)
        previous = Preview(delta: delta, document: update.document, start: update.replaceFrom)
        return Update(document: update.document, replaceFrom: min(changed, update.replaceFrom))
    }

    private func previewUpdate(for delta: MarkdownStream.Update) -> Update {
        let start = delta.replaceFrom
        let firstChild = offsets[start]
        let context = RichMarkdownConversionContext(documentID: documentID, streaming: true)
        var tailNodes: [RichContentNode] = []
        tailNodes.reserveCapacity(delta.blocks.count)
        for (offset, block) in delta.blocks.enumerated() {
            tailNodes.append(contentsOf: parser.convert(.block(block), context: context.appendingPath(start + offset)))
        }
        var previewChildren: [RichContentNode] = []
        previewChildren.reserveCapacity(firstChild + tailNodes.count)
        previewChildren.append(contentsOf: children[..<firstChild])
        previewChildren.append(contentsOf: tailNodes)
        return Update(
            document: RichContentDocument(id: documentID, children: previewChildren),
            replaceFrom: firstChild
        )
    }

    private mutating func convert(_ delta: MarkdownStream.Update, isFinal: Bool) -> Update {
        let start = delta.replaceFrom
        var firstChild = offsets[start]
        offsets.removeSubrange((start + 1)...)
        children.removeSubrange(firstChild...)
        let context = RichMarkdownConversionContext(documentID: documentID, streaming: !isFinal)

        // A quote can end while its nested fence is still open. Only revisit those
        // committed blocks when finalizing, without invalidating every later tick.
        pendingCode = pendingCode.filter { $0.key < start }
        if isFinal {
            for (index, block) in pendingCode {
                let nodes = parser.convert(.block(block), context: context.appendingPath(index))
                let range = offsets[index]..<offsets[index + 1]
                // Finalization only changes the code content's streaming flag.
                assert(range.count == nodes.count)
                children.replaceSubrange(range, with: nodes)
                firstChild = min(firstChild, range.lowerBound)
            }
            pendingCode.removeAll()
        }
        for (offset, block) in delta.blocks.enumerated() {
            let index = start + offset
            let nodes = parser.convert(.block(block), context: context.appendingPath(index))
            if !isFinal, nodes.contains(where: Self.hasOpenCode) {
                pendingCode[index] = block
            }
            children.append(contentsOf: nodes)
            offsets.append(children.count)
        }
        return Update(document: RichContentDocument(id: documentID, children: children), replaceFrom: firstChild)
    }

    private static func hasOpenCode(_ node: RichContentNode) -> Bool {
        node.content(as: RichCodeBlockContent.self)?.isStreaming == true || node.children.contains(where: hasOpenCode)
    }
}
