import Foundation

/// Repair only the open tail. Complete constructs, escaped punctuation and code
/// payloads pass through to MarkdownSyntax unchanged.
enum MarkdownInlinePreview {
    private struct Label {
        let start: Int
        let image: Bool
        let styleDepth: Int
    }

    static func repair(_ source: String, options: RichMarkdownPreviews) -> String {
        guard source.contains(where: { "[!`*_~<\\".contains($0) }) else { return source }
        let chars = Array(source)
        let end = chars.count
        var i = 0
        var styles: [String] = []
        var labels: [Label] = []
        var hiddenBrackets = IndexSet()
        var cut = end
        var suffix = ""

        func closeStyles(to depth: Int) -> String {
            var result = ""
            while styles.count > depth { result += styles.removeLast() }
            return result
        }
        func preview(_ label: Label, until limit: Int) {
            if label.image {
                guard options.contains(.images) else { return }
                cut = label.start
                suffix = "![](\(RichMarkdownImageConverter.previewSource))"
                if styles.count > label.styleDepth { styles.removeSubrange(label.styleDepth...) }
            } else if options.contains(.links) {
                cut = limit
                // Leave only the label. No provisional href can enter hit testing.
                hiddenBrackets.insert(label.start)
                suffix += closeStyles(to: label.styleDepth)
            }
        }

        scan: while i < end {
            let c = chars[i]
            let next: Character? = i + 1 < end ? chars[i + 1] : nil
            if c == "\\" {
                if next == "(", options.contains(.math) {
                    var j = i + 2
                    while j + 1 < end && !(chars[j] == "\\" && chars[j + 1] == ")") { j += 1 }
                    if j + 1 < end { i = j + 2; continue }
                    if i + 2 == end { cut = i }
                    else { suffix = chars.last == "\\" ? ")" : "\\)" }
                    break
                }
                if next == "!", i + 2 < end, chars[i + 2] == "[" { i += 3 }
                else { i += 2 }
                continue
            }
            if c == "`" {
                let width = run(of: c, at: i, in: chars)
                var j = i + width
                while j < end {
                    if chars[j] != c { j += 1; continue }
                    let count = run(of: c, at: j, in: chars)
                    if count == width { i = j + count; continue scan }
                    j += count
                }
                if options.contains(.inlineCode) {
                    if i + width == end { cut = i }
                    else {
                        let trailing = chars.reversed().prefix(while: { $0 == c }).count
                        if trailing < width { cut -= trailing }
                        else if trailing > width { suffix = " " }
                        suffix += String(repeating: c, count: width)
                    }
                }
                break
            }
            if c == "<", let next, next.isLetter || "/!?".contains(next) {
                if let stop = chars[i...].firstIndex(of: ">") { i = stop + 1; continue }
                if options.contains(.html) { cut = i; break }
            }
            if c == "!" && next == "[" || c == "[" {
                if c == "[", next == "^" { i += 1; continue }
                labels.append(Label(start: i, image: c == "!", styleDepth: styles.count))
                i += c == "!" ? 2 : 1
                continue
            }
            if c == "]", let label = labels.popLast() {
                if next == "(" {
                    if let stop = destinationEnd(in: chars, from: i + 2) {
                        if styles.count > label.styleDepth { styles.removeSubrange(label.styleDepth...) }
                        i = stop
                        continue
                    }
                    preview(label, until: i)
                    break
                }
                if next == nil {
                    preview(label, until: i)
                    break
                }
                if next == "[" {
                    guard let stop = chars[(i + 2)...].firstIndex(of: "]") else {
                        preview(label, until: i)
                        break
                    }
                    i = stop + 1
                    continue
                }
            }
            if options.contains(.emphasis), "*_~".contains(c) {
                let width = run(of: c, at: i, in: chars)
                let left: Character? = i > 0 ? chars[i - 1] : nil
                i += width
                let right: Character? = i < end ? chars[i] : nil
                if width > 3 || (c == "~" && width != 2) { continue }
                if c == "_", left?.isLetter == true, right?.isLetter == true { continue }
                var remaining = width
                if let left, !left.isWhitespace {
                    while let top = styles.last, top.first == c, remaining >= top.count {
                        remaining -= styles.removeLast().count
                    }
                    if remaining > 0, i == end, styles.last?.first == c {
                        cut -= remaining
                        break
                    }
                }
                if remaining > 0, let right, !right.isWhitespace,
                   !(c == "_" && left?.isLetter == true) {
                    styles.append(String(repeating: c, count: remaining))
                } else if remaining == width && right == nil && (left == nil || left?.isWhitespace == true) {
                    cut -= width
                }
                continue
            }
            if c == "!", next == nil, options.contains(.images), i == 0 || chars[i - 1].isWhitespace {
                cut = i
            }
            i += 1
        }
        if let label = labels.first { preview(label, until: cut) }
        if !styles.isEmpty, suffix.isEmpty {
            while cut > 0 && chars[cut - 1].isWhitespace { cut -= 1 }
        }
        suffix += closeStyles(to: 0)
        if !hiddenBrackets.isEmpty {
            return String(chars.indices.prefix(cut).compactMap { hiddenBrackets.contains($0) ? nil : chars[$0] }) + suffix
        }
        if cut == end && suffix.isEmpty { return source }
        return String(chars[..<cut]) + suffix
    }

    private static func run(of marker: Character, at start: Int, in chars: [Character]) -> Int {
        var end = start + 1
        while end < chars.count && chars[end] == marker { end += 1 }
        return end - start
    }

    // Return the first index after a complete destination, including any title.
    private static func destinationEnd(in chars: [Character], from start: Int) -> Int? {
        var depth = 1
        var terminator: Character?
        var escaped = false
        var afterSpace = true
        for i in start..<chars.count {
            let c = chars[i]
            if escaped { escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if let stop = terminator {
                if c == stop { terminator = nil }
            } else if afterSpace && c == "<" { terminator = ">" }
            else if afterSpace && (c == "'" || c == "\"") { terminator = c }
            else if c == "(" { depth += 1 }
            else if c == ")" {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            afterSpace = c.isWhitespace
        }
        return nil
    }
}
