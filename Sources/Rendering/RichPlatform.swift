#if os(macOS)
import AppKit

public typealias RichPlatformView = NSView
public typealias RichFont = NSFont
public typealias RichColor = NSColor
public typealias RichImage = NSImage
public typealias RichEdgeInsets = RichContainerInsets
public enum RichImageContentMode: Int, Sendable { case scaleAspectFit, scaleAspectFill, scaleToFill, center }
package typealias RichAppearance = NSAppearance.Name

enum RichPlatform {
    static let cacheNotifications = [NSApplication.didHideNotification, NSApplication.didResignActiveNotification]
    static func symbol(_ name: String, size: CGFloat? = nil) -> NSImage? {
        guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        guard let size else { return icon }
        return icon.withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    }
}

extension NSAppearance.Name {
    // Without a drawing context, currentDrawing() falls back to the main-thread-only NSApp.effectiveAppearance.
    static var richCurrent: Self? { Thread.isMainThread ? NSAppearance.currentDrawing().name : nil }

    package func performAsCurrent(_ body: () -> Void) {
        let appearance = NSAppearance(named: self) ?? NSAppearance(named: .aqua)!
        appearance.performAsCurrentDrawingAppearance(body)
    }
}

extension NSColor {
    @usableFromInline static var label: NSColor { .labelColor }
    @usableFromInline static var secondaryLabel: NSColor { .secondaryLabelColor }
    @usableFromInline static var secondarySystemBackground: NSColor { .controlBackgroundColor }
    @usableFromInline static var secondarySystemFill: NSColor { .separatorColor }
    @usableFromInline static var systemBackground: NSColor { .windowBackgroundColor }
    @usableFromInline static var separator: NSColor { .separatorColor }
    @usableFromInline static var link: NSColor { .linkColor }
}

extension NSImage {
    var richCGImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}

extension NSFont {
    var lineHeight: CGFloat { ceil(ascender - descender + leading) }
    func richResized(to size: CGFloat) -> NSFont { NSFont(descriptor: fontDescriptor, size: size) ?? self }
    var richItalic: NSFont {
        let transform = AffineTransform(m11: 1, m12: 0, m21: 0.2, m22: 1, tX: 0, tY: 0)
        return NSFont(descriptor: fontDescriptor.withMatrix(transform), size: pointSize) ?? self
    }
}

extension CGRect {
    func inset(by i: RichEdgeInsets) -> CGRect {
        CGRect(x: minX + i.left, y: minY + i.top, width: width - i.left - i.right, height: height - i.top - i.bottom)
    }
}
#else
import UIKit

public typealias RichPlatformView = UIView
public typealias RichFont = UIFont
public typealias RichColor = UIColor
public typealias RichImage = UIImage
public typealias RichEdgeInsets = UIEdgeInsets
public typealias RichImageContentMode = UIView.ContentMode
package typealias RichAppearance = UITraitCollection

enum RichPlatform {
    static let cacheNotifications = [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification]
    static func symbol(_ name: String, size: CGFloat? = nil) -> UIImage? {
        UIImage(systemName: name, withConfiguration: size.map { UIImage.SymbolConfiguration(pointSize: $0, weight: .regular) })
    }
}

extension UITraitCollection {
    static var richCurrent: UITraitCollection { .current }
}

extension UIImage {
    var richCGImage: CGImage? { cgImage }
}

extension UIFont {
    func richResized(to size: CGFloat) -> UIFont { withSize(size) }
    var richItalic: UIFont {
        let matrix = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return UIFont(descriptor: fontDescriptor.withMatrix(matrix), size: pointSize)
    }
}
#endif
