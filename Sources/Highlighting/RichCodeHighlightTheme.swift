import RichTextView

public extension RichCodeBlockStyle.Theme {
    init(name: String) {
        self.init(name: name) { theme, font in
            RichSyntaxHighlighter(theme: theme, font: font)
        }
    }

    static let github = Self(name: "github")
    static let xcode = Self(name: "xcode")
    static let monokai = Self(name: "monokai")
    static let dracula = Self(name: "dracula")
}
