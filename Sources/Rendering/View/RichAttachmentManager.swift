#if canImport(UIKit)
import UIKit

@MainActor
final class RichAttachmentManager {
    private struct MountedAttachment {
        let reuseIdentifier: String
        let provider: any RichAttachmentViewProvider
        let view: UIView
    }

    private weak var hostView: UIView?
    private weak var ownerViewController: UIViewController?
    private var mounted: [String: MountedAttachment] = [:]
    private var allRunBoxes: [RichAttachmentRunBox] = []
    private var visibleRect: CGRect?
    private var lastSyncedVisibleRect: CGRect?
    private var tableImages: [String: UIImage] = [:]

    init(hostView: UIView) {
        self.hostView = hostView
    }

    func apply(_ runBoxes: [RichAttachmentRunBox]) {
        updateOwnerViewController()
        allRunBoxes = runBoxes
        lastSyncedVisibleRect = nil
        syncMountedAttachments(updatesExisting: true)
    }

    func updateVisibleRect(_ rect: CGRect?) {
        guard visibleRect != rect else { return }
        visibleRect = rect
        guard !allRunBoxes.isEmpty || !mounted.isEmpty else { return }
        if let rect, !rect.isNull, !rect.isEmpty,
           let last = lastSyncedVisibleRect, !last.isNull, !last.isEmpty,
           abs(rect.minY - last.minY) < 128,
           abs(rect.maxY - last.maxY) < 128,
           abs(rect.minX - last.minX) < 128,
           abs(rect.maxX - last.maxX) < 128 {
            return
        }
        syncMountedAttachments(updatesExisting: false)
    }

    private func syncMountedAttachments(updatesExisting: Bool) {
        lastSyncedVisibleRect = visibleRect
        let activeBoxes: [RichAttachmentRunBox]
        if let visibleRect {
            if visibleRect.isNull || visibleRect.isEmpty {
                activeBoxes = []
            } else {
                let keepRect = visibleRect.insetBy(
                    dx: -visibleRect.width * 0.5,
                    dy: -visibleRect.height * 0.75
                )
                activeBoxes = allRunBoxes.filter {
                    $0.contentFrame.intersects(keepRect) || $0.frame.intersects(keepRect)
                }
            }
        } else {
            activeBoxes = allRunBoxes
        }

        let requiredIDs = Set(activeBoxes.map(\.id))
        let removedIDs = mounted.keys.filter { !requiredIDs.contains($0) }
        removedIDs.forEach(unmount)

        for runBox in activeBoxes {
            let element = runBox.element
            if let current = mounted[element.id],
               current.reuseIdentifier == element.reuseIdentifier {
                guard updatesExisting else { continue }
                if (current.provider as AnyObject) !== (element.provider as AnyObject) {
                    element.provider.updateView(current.view)
                }
                current.view.frame = runBox.contentFrame.integral
                if current.view.superview !== hostView {
                    hostView?.addSubview(current.view)
                }
                mounted[element.id] = MountedAttachment(
                    reuseIdentifier: element.reuseIdentifier,
                    provider: element.provider,
                    view: current.view
                )
                continue
            }

            unmount(element.id)
            let view = reusePool?.dequeue(reuseIdentifier: element.reuseIdentifier) ?? element.provider.makeView()
            element.provider.updateView(view)
            if !tableImages.isEmpty, let table = view as? RichTableView {
                table.canvas?.updateImages(tableImages)
            }
            view.frame = runBox.contentFrame.integral
            hostView?.addSubview(view)
            mounted[element.id] = MountedAttachment(
                reuseIdentifier: element.reuseIdentifier,
                provider: element.provider,
                view: view
            )
        }
    }

    func updateTableImages(_ images: [String: UIImage]) {
        tableImages = images
        for item in mounted.values {
            (item.view as? RichTableView)?.canvas?.updateImages(images)
        }
    }

    func view(for id: String) -> UIView? { mounted[id]?.view }

    func prepareForReuse() {
        updateOwnerViewController()
        allRunBoxes.removeAll()
        visibleRect = nil
        lastSyncedVisibleRect = nil
        tableImages.removeAll()
        let ids = Array(mounted.keys)
        ids.forEach(unmount)
    }

    private func updateOwnerViewController() {
        var responder: UIResponder? = hostView
        while let current = responder {
            if let owner = current as? UIViewController {
                ownerViewController = owner
                return
            }
            responder = current.next
        }
        ownerViewController = nil
    }

    private var reusePool: RichAttachmentReusePool? {
        ownerViewController.map { RichAttachmentPoolRegistry.shared.pool(for: $0) }
    }

    private func unmount(_ elementID: String) {
        guard let attachment = mounted.removeValue(forKey: elementID) else { return }
        attachment.provider.prepareForReuse(attachment.view)
        attachment.view.removeFromSuperview()
        reusePool?.enqueue(attachment.view, for: attachment.reuseIdentifier)
    }
}

@MainActor
private final class RichAttachmentPoolRegistry {
    static let shared = RichAttachmentPoolRegistry()
    private typealias PagePools = NSMapTable<UIViewController, RichAttachmentReusePool>
    private var pools = PagePools.weakToStrongObjects()
    private static var lifetimeKey: UInt8 = 0

    private init() {
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                   object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pools.removeAllObjects() }
        }
    }

    func pool(for owner: UIViewController) -> RichAttachmentReusePool {
        if let pool = pools.object(forKey: owner) { return pool }
        let pool = RichAttachmentReusePool()
        pools.setObject(pool, forKey: owner)
        if objc_getAssociatedObject(owner, &Self.lifetimeKey) == nil {
            objc_setAssociatedObject(owner, &Self.lifetimeKey, PageLifetime(), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        return pool
    }

    // NSMapTable can retain a value after its weak key dies. Drop those entries
    // at controller teardown, even if no other host ever accesses the registry.
    private func discardReleasedPages() {
        let livePools = PagePools.weakToStrongObjects()
        for case let owner as UIViewController in pools.keyEnumerator() {
            livePools.setObject(pools.object(forKey: owner), forKey: owner)
        }
        pools = livePools
    }

    private final class PageLifetime {
        deinit {
            if Thread.isMainThread {
                MainActor.assumeIsolated { RichAttachmentPoolRegistry.shared.discardReleasedPages() }
            } else {
                DispatchQueue.main.async { RichAttachmentPoolRegistry.shared.discardReleasedPages() }
            }
        }
    }
}

@MainActor
private final class RichAttachmentReusePool {
    private var pools: [String: [UIView]] = [:]
    private var count = 0

    func enqueue(_ view: UIView, for identifier: String) {
        guard count < 12, (pools[identifier]?.count ?? 0) < 4 else { return }
        pools[identifier, default: []].append(view)
        count += 1
    }

    func dequeue(reuseIdentifier: String) -> UIView? {
        guard let view = pools[reuseIdentifier]?.popLast() else { return nil }
        if pools[reuseIdentifier]?.isEmpty == true { pools.removeValue(forKey: reuseIdentifier) }
        count -= 1
        return view
    }
}
#endif
