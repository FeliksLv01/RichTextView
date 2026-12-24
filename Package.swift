// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "RichTextView",
    defaultLocalization: "en",
    platforms: [.iOS(.v15), .macOS(.v14)],
    products: [
        .library(name: "RichTextView", targets: ["RichTextView"]),
        .library(name: "RichTextViewHighlighting", targets: ["RichTextViewHighlighting"]),
        .library(name: "RichTextViewMath", targets: ["RichTextViewMath"]),
        .library(name: "RichTextViewMarkdown", targets: ["RichTextViewMarkdown"])
    ],
    dependencies: [
        .package(url: "https://github.com/FeliksLv01/SyntaxHighlightKit.git", .upToNextMinor(from: "0.2.1")),
        .package(url: "https://github.com/FeliksLv01/MarkdownSyntax.git", .upToNextMinor(from: "0.2.2"))
    ],
    targets: [
        .binaryTarget(
            name: "iosMath",
            url: "https://github.com/FeliksLv01/RichTextViewBinaries/releases/download/iosMath-2.5.0.2/iosMath.xcframework.zip",
            checksum: "c7850946f56d479fd3bb0ec0842d1ed3622b26927d8f1016f950e9ccd2a271c7"
        ),
        .target(
            name: "RichTextView",
            path: "Sources",
            exclude: ["Markdown", "Highlighting", "Math"],
            resources: [.process("Resources")]
        ),
        .target(
            name: "RichTextViewMarkdown",
            dependencies: ["RichTextView", .product(name: "MarkdownSyntax", package: "MarkdownSyntax")],
            path: "Sources/Markdown"
        ),
        .target(
            name: "RichTextViewHighlighting",
            dependencies: ["RichTextView", .product(name: "SyntaxHighlightKit", package: "SyntaxHighlightKit")],
            path: "Sources/Highlighting"
        ),
        .target(
            name: "RichTextViewMath",
            dependencies: ["RichTextView", .target(name: "iosMath", condition: .when(platforms: [.iOS]))],
            path: "Sources/Math"
        ),
        .testTarget(
            name: "RichTextViewTests",
            dependencies: ["RichTextView", "RichTextViewMarkdown", "RichTextViewMath", "RichTextViewHighlighting", .target(name: "iosMath", condition: .when(platforms: [.iOS])), .product(name: "MarkdownSyntax", package: "MarkdownSyntax")],
            path: "Tests/RichTextViewTests"
        )
    ]
)
