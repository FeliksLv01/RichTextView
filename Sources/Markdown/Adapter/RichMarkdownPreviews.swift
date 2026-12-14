import Foundation
import MarkdownSyntax

/// Display-only repairs for an append-only stream. Pass [] for exact prefix parsing.
public struct RichMarkdownPreviews: OptionSet, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let links = Self(rawValue: 1 << 0)
    public static let images = Self(rawValue: 1 << 1)
    public static let emphasis = Self(rawValue: 1 << 2)
    public static let inlineCode = Self(rawValue: 1 << 3)
    public static let math = Self(rawValue: 1 << 4)
    public static let tables = Self(rawValue: 1 << 5)
    public static let blockMarkers = Self(rawValue: 1 << 6)
    public static let html = Self(rawValue: 1 << 7)
    public static let all: Self = [.links, .images, .emphasis, .inlineCode, .math, .tables, .blockMarkers, .html]
}

struct MarkdownPreviewTail {
    private var line = ""
    private var previous = ""
    private var mathEnd: String?
    private var inTable = false

    mutating func drain() -> String {
        defer { self = Self() }
        return line
    }

    mutating func append(_ text: String) -> String? {
        guard let newline = text.lastIndex(where: { $0.isNewline }) else {
            line.append(text)
            return nil
        }
        let end = text.index(after: newline)
        let complete = line + text[..<end]
        line = String(text[end...])
        for part in complete.dropLast().split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
            previous = part.trimmingCharacters(in: .whitespaces)
            mathEnd = Self.mathCloser(previous, continuing: mathEnd)
        }
        return complete
    }

    mutating func didCommit(_ block: MarkdownBlock?) {
        if case .table = block { inTable = !previous.isEmpty } else { inTable = false }
        if case .code = block?.lastLeaf { mathEnd = nil }
        if case .html = block?.lastLeaf { mathEnd = nil }
    }

    private static func mathCloser(_ text: String, continuing end: String?) -> String? {
        if let end { return text.hasSuffix(end) ? nil : end }
        if text.hasPrefix("$$") { return text.count > 2 && text.hasSuffix("$$") ? nil : "$$" }
        if text.hasPrefix("\\["), !text.contains("](") { return text.hasSuffix("\\]") ? nil : "\\]" }
        return nil
    }

    func preview(from base: MarkdownStream, options: RichMarkdownPreviews) -> MarkdownStream.Update {
        func parse(_ suffix: String) -> MarkdownStream.Update {
            var draft = base
            return draft.append(suffix)
        }
        let raw = parse(line)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        switch raw.blocks.last?.lastLeaf {
        case .code(_, _, let closed):
            // Keep partial closing fences out of the copyable code, even in a quote/list.
            if !closed, options.contains(.blockMarkers),
               let marker = trimmed.last, marker == "`" || marker == "~" {
                let prefix = line.drop(while: { $0 == " " || $0 == ">" || $0 == "\t" })
                if !prefix.isEmpty, prefix.allSatisfy({ $0 == marker }),
                   case .code(_, _, true) = parse(line + String(repeating: marker, count: 3)).blocks.last?.lastLeaf {
                    return parse("")
                }
            }
            return raw
        case .math: return raw
        case .html: return raw
        default: break
        }

        // Definitions can resolve an earlier reference to a partial URL.
        // Wait for a real line boundary before publishing the destination.
        if options.contains(.links), trimmed.first == "[", trimmed.contains("]:"),
           trimmed.firstIndex(of: "]") == trimmed.range(of: "]:")?.lowerBound {
            return parse("")
        }
        if options.contains(.math), let end = Self.mathCloser(trimmed, continuing: mathEnd) {
            let source = trimmed == String(end.prefix(1)) ? "" : line
            let preview = parse(source + "\n" + end)
            if case .math = preview.blocks.last { return preview }
            if trimmed == "$$" || trimmed == "\\[" { return parse("") }
        }
        if options.contains(.tables), !inTable {
            // Only accept a synthetic separator when MarkdownSyntax confirms a table.
            if let separator = Self.separator(for: previous),
               trimmed.allSatisfy({ "|:- \t".contains($0) }) {
                let table = parse(separator)
                if case .table = table.blocks.last { return table }
            }
            if let separator = Self.separator(for: trimmed) {
                let table = parse(line + "\n" + separator)
                if case .table = table.blocks.last { return table }
            }
        }
        if options.contains(.blockMarkers), Self.isPendingMarker(trimmed) { return parse("") }
        let display = MarkdownInlinePreview.repair(line, options: options)
        return display == line ? raw : parse(display)
    }

    private static func separator(for header: String) -> String? {
        guard header.first == "|", header.dropFirst().contains("|"),
              header.contains(where: { !"|:- \t".contains($0) }) else { return nil }
        let body = header.dropFirst().dropLast(header.last == "|" ? 1 : 0)
        var count = 1
        var escaped = false
        for c in body {
            if c == "|" && !escaped { count += 1 }
            escaped = c == "\\" && !escaped
        }
        return "|" + String(repeating: "---|", count: count)
    }

    private static func isPendingMarker(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        if "#>-+=*~`".contains(first), text.allSatisfy({ $0 == first }) {
            return text.count < 3 || (first == "#" && text.count <= 6)
        }
        if text.last == "." || text.last == ")" {
            return (2...10).contains(text.count) && text.dropLast().allSatisfy(\.isNumber)
        }
        return false
    }
}

private extension MarkdownBlock {
    var lastLeaf: MarkdownBlock? {
        switch self {
        case .quote(let blocks), .footnoteDefinition(_, let blocks): return blocks.last?.lastLeaf
        case .list(_, let items): return items.last?.blocks.last?.lastLeaf
        default: return self
        }
    }
}
