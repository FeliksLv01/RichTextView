#if os(macOS)
import AppKit
import SyntaxHighlightKit

struct MacCodePalette {
    private typealias Attributes = [NSAttributedString.Key: Any]

    let backgroundColor: NSColor
    private let base: Attributes
    private let styles: [String: Attributes]

    init?(name: String, font: NSFont) {
        guard let palette = HighlightPalette(rawValue: name) else { return nil }
        var styles: [String: Attributes] = [:]

        func color(_ rgb: UInt32, alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }

        func style(_ scopes: String, _ foreground: UInt32? = nil, background: UInt32? = nil,
                   alpha: CGFloat = 1, trait: NSFontDescriptor.SymbolicTraits? = nil) {
            var attributes = Attributes()
            if let foreground { attributes[.foregroundColor] = color(foreground, alpha: alpha) }
            if let background { attributes[.backgroundColor] = color(background) }
            if let trait {
                let descriptor = font.fontDescriptor
                let variant = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(trait))
                attributes[.font] = NSFont(descriptor: variant, size: font.pointSize) ?? font
            }
            for scope in scopes.split(separator: " ") {
                styles[String(scope)] = attributes
            }
        }

        // Match SyntaxHighlightKit's bundled Highlight.js themes. Its palette styles are UIKit-only.
        switch palette {
        case .github, .githubDark:
            let dark = palette == .githubDark
            backgroundColor = color(dark ? 0x0d1117 : 0xffffff)
            let text: UInt32 = dark ? 0xc9d1d9 : 0x24292e
            style("root subst", text)
            style("doctag keyword template-tag template-variable type", dark ? 0xff7b72 : 0xd73a49)
            style("title", dark ? 0xd2a8ff : 0x6f42c1)
            style("attr attribute literal meta number operator variable selector-attr selector-class selector-id", dark ? 0x79c0ff : 0x005cc5)
            style("regexp string", dark ? 0xa5d6ff : 0x032f62)
            style("built_in symbol", dark ? 0xffa657 : 0xe36209)
            style("comment code formula", dark ? 0x8b949e : 0x6a737d)
            style("name quote selector-tag selector-pseudo", dark ? 0x7ee787 : 0x22863a)
            style("section", dark ? 0x1f6feb : 0x005cc5, trait: .bold)
            style("bullet", dark ? 0xf2cc60 : 0x735c0f)
            style("emphasis", text, trait: .italic)
            style("strong", text, trait: .bold)
            style("addition", dark ? 0xaff5b4 : 0x22863a, background: dark ? 0x033a16 : 0xf0fff4)
            style("deletion", dark ? 0xffdcd7 : 0xb31d28, background: dark ? 0x67060c : 0xffeef0)
        case .xcode:
            backgroundColor = color(0xffffff)
            style("root subst", 0x000000)
            style("comment quote", 0x007400)
            style("tag attribute keyword selector-tag literal name", 0xaa0d91)
            style("variable template-variable", 0x3f6e74)
            style("code string", 0xc41a16)
            style("regexp link", 0x0e0eff)
            style("title symbol bullet number", 0x1c00cf)
            style("section meta", 0x643820)
            style("type built_in params", 0x5c2699)
            style("attr", 0x836c28)
            style("formula", background: 0xeeeeee, trait: .italic)
            style("addition", background: 0xbaeeba)
            style("deletion", background: 0xffc8bd)
            style("selector-id selector-class", 0x9b703f)
            style("doctag strong", trait: .bold)
            style("emphasis", trait: .italic)
        case .monokai:
            backgroundColor = color(0x272822)
            style("root", 0xdddddd)
            style("tag strong number name", 0xf92672)
            style("keyword selector-tag literal", 0xf92672, trait: .bold)
            style("code", 0x66d9ef)
            style("attribute attr symbol regexp link", 0xbf79db)
            style("string bullet subst emphasis built_in selector-attr selector-pseudo addition variable template-tag template-variable", 0xa6e22e)
            style("title section type", 0xa6e22e, trait: .bold)
            style("comment quote deletion meta", 0x75715e)
            style("doctag selector-id", trait: .bold)
        case .dracula:
            backgroundColor = color(0x282936)
            style("root subst punctuation", 0xe9e9f4)
            style("comment", 0x626483)
            style("tag attribute section", 0x62d6e8)
            style("operator", 0xe9e9f4, alpha: 0.7)
            style("bullet variable template-variable selector-tag name deletion", 0xea51b2)
            style("symbol number link attr literal type template-tag keyword", 0xb45bcf)
            style("title meta", 0x00f769)
            style("strong", 0x00f769, trait: .bold)
            style("code addition string", 0xebff87)
            style("built_in doctag quote regexp", 0xa1efe4)
            style("emphasis", 0xb45bcf, trait: .italic)
            style("meta-keyword", trait: .bold)
        default:
            return nil
        }
        self.styles = styles
        var base = styles["root"] ?? [:]
        base[.font] = font
        self.base = base
    }

    func render(_ source: String, tokens: [HighlightToken]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: source, attributes: base)
        result.beginEditing()
        // Tokens use UTF-16 offsets, with nested scopes following their parents.
        for token in tokens {
            let scope = token.scope.firstIndex(of: ".").map { String(token.scope[..<$0]) } ?? token.scope
            let range = token.range
            guard let attributes = styles[scope], range.location >= 0, range.length > 0,
                  range.location <= result.length, range.length <= result.length - range.location else { continue }
            result.addAttributes(attributes, range: range)
        }
        result.endEditing()
        return result
    }
}
#endif
