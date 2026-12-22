/// A CSS theme bundled with HighlighterSwift, identified by its filename without .css.
public struct RichCodeHighlightTheme: Hashable, Sendable {
    let name: String

    public init(name: String) {
        self.name = name
    }

    public static var `default`: Self { .github }
    public static let github = Self.preset(.github)
    public static let xcode = Self.preset(.xcode)
    public static let monokai = Self.preset(.monokai)
    public static let dracula = Self.preset(.dracula)

    public static func preset(_ preset: RichCodeHighlightThemePreset) -> Self {
        Self(name: preset.rawValue)
    }
}

public enum RichCodeHighlightThemePreset: String, CaseIterable, Sendable {
    case github
    case xcode
    case monokai
    case dracula
}
