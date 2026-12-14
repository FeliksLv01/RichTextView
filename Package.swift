// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "RichTextView",
    defaultLocalization: "en",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "RichTextView", targets: ["RichTextView"]),
        .library(name: "RichTextViewHighlighting", targets: ["RichTextViewHighlighting"]),
        .library(name: "RichTextViewMath", targets: ["RichTextViewMath"]),
        .library(name: "RichTextViewMarkdown", targets: ["RichTextViewMarkdown"])
    ],
    dependencies: [
        .package(url: "https://github.com/FeliksLv01/MarkdownSyntax.git", .upToNextMinor(from: "0.2.0"))
    ],
    targets: [
        .binaryTarget(
            name: "TreeSitter",
            url: "https://github.com/FeliksLv01/RichTextViewBinaries/releases/download/tree-sitter-0.25.10.2/TreeSitter.xcframework.zip",
            checksum: "5fac4aff46f9f37a9a6b84f013a0f10f1262a10707a61c08d3a847197cb44fbf"
        ),
        .binaryTarget(
            name: "SwiftTreeSitter",
            url: "https://github.com/FeliksLv01/RichTextViewBinaries/releases/download/tree-sitter-0.25.10.2/SwiftTreeSitter.xcframework.zip",
            checksum: "9654d1151b6f6da90186bfd1ceab146f0b1e779294226602da1741d2a7750653"
        ),
        .binaryTarget(
            name: "TreeSitterSwift",
            url: "https://github.com/FeliksLv01/RichTextViewBinaries/releases/download/tree-sitter-0.25.10.2/TreeSitterSwift.xcframework.zip",
            checksum: "5f49f40984a4258c10ffd24eb401cee5bd18ee048ce63a3b2e1a94d8b20fffe8"
        ),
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
            dependencies: ["RichTextView", "TreeSitter", "SwiftTreeSitter", "TreeSitterSwift"],
            path: "Sources/Highlighting"
        ),
        .target(
            name: "RichTextViewMath",
            dependencies: ["RichTextView", "iosMath"],
            path: "Sources/Math"
        ),
        .testTarget(
            name: "RichTextViewTests",
            dependencies: ["RichTextView", "RichTextViewMarkdown", "RichTextViewMath", "RichTextViewHighlighting", "iosMath", .product(name: "MarkdownSyntax", package: "MarkdownSyntax")],
            path: "Tests/RichTextViewTests"
        )
    ]
)
