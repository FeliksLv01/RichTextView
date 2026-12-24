#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class RichTableViewProvider: RichAttachmentViewProvider, @unchecked Sendable {
    static let reuseIdentifier = "RichTextView.Table"
    let model: RichTableLayoutModel

    init(model: RichTableLayoutModel) {
        self.model = model
    }

    @MainActor
    func makeView() -> RichPlatformView {
        RichTableView()
    }

    @MainActor
    func updateView(_ view: RichPlatformView) {
        (view as? RichTableView)?.apply(model)
    }

    @MainActor
    func prepareForReuse(_ view: RichPlatformView) {
        (view as? RichTableView)?.prepareForReuse()
    }
}
