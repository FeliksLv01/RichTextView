import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class RichInlineImageAttachment: Sendable {
    let identifier: String
    let image: RichImage?
    let size: CGSize
    let contentInsets: RichEdgeInsets
    let contentMode: RichImageContentMode
    let tintColor: RichColor?
    let ascent: CGFloat
    let descent: CGFloat

    init(
        identifier: String,
        image: RichImage?,
        size: CGSize,
        contentInsets: RichEdgeInsets,
        font: RichFont,
        contentMode: RichImageContentMode,
        tintColor: RichColor?
    ) {
        self.identifier = identifier
        self.image = image
        self.size = size
        self.contentInsets = contentInsets
        self.contentMode = contentMode
        self.tintColor = tintColor
        let baselineOffset = (font.ascender + font.descender - size.height) / 2
        ascent = max(0, size.height + baselineOffset)
        descent = max(0, -baselineOffset)
    }
}

final class ExclusiveCoreTextPool<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var idle: [Value]
    private let maxIdle: Int
    private let makeValue: () -> Value

    init(initial: Value, maxIdle: Int = 2, makeValue: @escaping () -> Value) {
        self.idle = [initial]
        self.maxIdle = max(1, maxIdle)
        self.makeValue = makeValue
    }

    func withValue<R: Sendable>(_ body: (Value) throws -> R) rethrows -> R {
        let value = lock.withLock { idle.popLast() } ?? makeValue()
        defer {
            lock.withLock {
                if idle.count < maxIdle {
                    idle.append(value)
                }
            }
        }
        return try body(value)
    }
}

final class RichInlineTextBadge: @unchecked Sendable {
    private let linePool: ExclusiveCoreTextPool<CTLine>

    let backgroundColor: RichColor
    let contentInsets: RichEdgeInsets
    let outerInsets: RichEdgeInsets
    let cornerRadius: CGFloat
    let borderColor: RichColor?
    let borderWidth: CGFloat
    let size: CGSize
    let textDescent: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    init(
        attributedText: NSAttributedString,
        contentInsets: RichEdgeInsets,
        outerInsets: RichEdgeInsets,
        cornerRadius: CGFloat,
        borderColor: RichColor? = nil,
        borderWidth: CGFloat = 0,
        baselineOffset: CGFloat
    ) {
        let mutableText = NSMutableAttributedString(attributedString: attributedText)
        let attributes = attributedText.length > 0
            ? attributedText.attributes(at: 0, effectiveRange: nil)
            : [:]
        backgroundColor = attributes[.backgroundColor] as? RichColor ?? .clear
        mutableText.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: mutableText.length))
        self.contentInsets = contentInsets
        self.outerInsets = outerInsets
        self.cornerRadius = max(0, cornerRadius)
        self.borderColor = borderColor
        self.borderWidth = max(0, borderWidth)
        let copiedText = mutableText.copy() as! NSAttributedString
        let initialLine = CTLineCreateWithAttributedString(copiedText)
        linePool = ExclusiveCoreTextPool(initial: initialLine) {
            CTLineCreateWithAttributedString(copiedText)
        }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(initialLine, &ascent, &descent, &leading))
        textDescent = descent
        let naturalAscent = ascent + leading + contentInsets.top + outerInsets.top
        let naturalDescent = descent + contentInsets.bottom + outerInsets.bottom
        self.ascent = max(0, naturalAscent + baselineOffset)
        self.descent = max(0, naturalDescent - baselineOffset)
        size = CGSize(
            width: ceil(width) + contentInsets.left + contentInsets.right + outerInsets.left + outerInsets.right,
            height: self.ascent + self.descent
        )
    }

    func withLine<R: Sendable>(_ body: (CTLine) throws -> R) rethrows -> R {
        try linePool.withValue(body)
    }
}

final class RichInlineViewAttachment: Sendable {
    let size: CGSize
    let ascent: CGFloat
    let descent: CGFloat

    init(metrics: RichAttachmentMetrics, font: RichFont) {
        size = metrics.occupiedSize
        switch metrics.verticalAlignment {
        case .center:
            let baselineOffset = (
                font.ascender + font.descender - size.height
            ) / 2
            ascent = max(0, size.height + baselineOffset)
            descent = max(0, -baselineOffset)
        case .top:
            ascent = max(0, font.ascender)
            descent = max(0, size.height - ascent)
        case .bottom:
            descent = max(0, -font.descender)
            ascent = max(0, size.height - descent)
        case .baseline:
            ascent = max(0, size.height)
            descent = 0
        }
    }
}

enum RichCoreTextAttribute {
    static let inlineImage = NSAttributedString.Key("io.github.felikslv01.rich-text-view.inline-image")
    static let inlineTextBadge = NSAttributedString.Key("io.github.felikslv01.rich-text-view.inline-text-badge")
    static let inlineViewAttachment = NSAttributedString.Key(
        "io.github.felikslv01.rich-text-view.inline-view-attachment"
    )
    static let truncationToken = NSAttributedString.Key("io.github.felikslv01.rich-text-view.truncation-token")
}

enum RichInlineRunFactory {
    static func viewAttachment(
        metrics: RichAttachmentMetrics,
        font: RichFont
    ) -> NSAttributedString {
        let attachment = RichInlineViewAttachment(
            metrics: metrics,
            font: font
        )
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { reference in
                Unmanaged<RichInlineViewAttachment>
                    .fromOpaque(reference).release()
            },
            getAscent: { reference in
                Unmanaged<RichInlineViewAttachment>
                    .fromOpaque(reference).takeUnretainedValue().ascent
            },
            getDescent: { reference in
                Unmanaged<RichInlineViewAttachment>
                    .fromOpaque(reference).takeUnretainedValue().descent
            },
            getWidth: { reference in
                Unmanaged<RichInlineViewAttachment>
                    .fromOpaque(reference).takeUnretainedValue().size.width
            }
        )
        guard let delegate = CTRunDelegateCreate(
            &callbacks,
            Unmanaged.passRetained(attachment).toOpaque()
        ) else {
            return NSAttributedString(string: "\u{FFFC}")
        }
        return NSAttributedString(
            string: "\u{FFFC}",
            attributes: [
                kCTRunDelegateAttributeName as NSAttributedString.Key: delegate,
                RichCoreTextAttribute.inlineViewAttachment: attachment,
                .foregroundColor: RichColor.clear
            ]
        )
    }

    static func image(
        identifier: String,
        image: RichImage?,
        size: CGSize,
        contentInsets: RichEdgeInsets,
        font: RichFont,
        contentMode: RichImageContentMode,
        tintColor: RichColor?
    ) -> NSAttributedString {
        let attachment = RichInlineImageAttachment(
            identifier: identifier,
            image: image,
            size: size,
            contentInsets: contentInsets,
            font: font,
            contentMode: contentMode,
            tintColor: tintColor
        )
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { reference in
                Unmanaged<RichInlineImageAttachment>.fromOpaque(reference).release()
            },
            getAscent: { reference in
                Unmanaged<RichInlineImageAttachment>.fromOpaque(reference).takeUnretainedValue().ascent
            },
            getDescent: { reference in
                Unmanaged<RichInlineImageAttachment>.fromOpaque(reference).takeUnretainedValue().descent
            },
            getWidth: { reference in
                Unmanaged<RichInlineImageAttachment>.fromOpaque(reference).takeUnretainedValue().size.width
            }
        )
        guard let delegate = CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(attachment).toOpaque()) else {
            return NSAttributedString(string: "\u{FFFC}")
        }
        return NSAttributedString(
            string: "\u{FFFC}",
            attributes: [
                kCTRunDelegateAttributeName as NSAttributedString.Key: delegate,
                RichCoreTextAttribute.inlineImage: attachment,
                .foregroundColor: RichColor.clear
            ]
        )
    }

    static func textBadge(
        attributedText: NSAttributedString,
        contentInsets: RichEdgeInsets,
        outerInsets: RichEdgeInsets,
        cornerRadius: CGFloat,
        borderColor: RichColor? = nil,
        borderWidth: CGFloat = 0,
        baselineOffset: CGFloat
    ) -> NSAttributedString {
        let badge = RichInlineTextBadge(
            attributedText: attributedText,
            contentInsets: contentInsets,
            outerInsets: outerInsets,
            cornerRadius: cornerRadius,
            borderColor: borderColor,
            borderWidth: borderWidth,
            baselineOffset: baselineOffset
        )
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { reference in
                Unmanaged<RichInlineTextBadge>.fromOpaque(reference).release()
            },
            getAscent: { reference in
                Unmanaged<RichInlineTextBadge>.fromOpaque(reference).takeUnretainedValue().ascent
            },
            getDescent: { reference in
                Unmanaged<RichInlineTextBadge>.fromOpaque(reference).takeUnretainedValue().descent
            },
            getWidth: { reference in
                Unmanaged<RichInlineTextBadge>.fromOpaque(reference).takeUnretainedValue().size.width
            }
        )
        guard let delegate = CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(badge).toOpaque()) else {
            return attributedText
        }
        return NSAttributedString(
            string: "\u{FFFC}",
            attributes: [
                kCTRunDelegateAttributeName as NSAttributedString.Key: delegate,
                RichCoreTextAttribute.inlineTextBadge: badge,
                .foregroundColor: RichColor.clear
            ]
        )
    }
}

enum RichImageDrawing {
    static func fittedRect(
        imageSize: CGSize,
        in rect: CGRect,
        contentInsets: RichEdgeInsets,
        contentMode: RichImageContentMode
    ) -> CGRect {
        let contentRect = rect.inset(by: contentInsets)
        guard contentRect.width > 0,
              contentRect.height > 0,
              contentMode == .scaleAspectFit,
              imageSize.width > 0,
              imageSize.height > 0 else { return contentRect }
        let scale = min(contentRect.width / imageSize.width, contentRect.height / imageSize.height)
        let fittedSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: contentRect.midX - fittedSize.width / 2,
            y: contentRect.midY - fittedSize.height / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    static func draw(
        _ image: CGImage,
        in rect: CGRect,
        tintColor: RichColor?,
        context: CGContext
    ) {
        guard let tintColor else {
            context.draw(image, in: rect)
            return
        }
        context.saveGState()
        context.clip(to: rect, mask: image)
        context.setFillColor(tintColor.cgColor)
        context.fill(rect)
        context.restoreGState()
    }
}
