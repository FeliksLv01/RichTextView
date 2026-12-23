import RichTextView
import UIKit

@MainActor
final class ExampleSelectionMenuPresenter: RichSelectionMenuPresenting {
    private var overlayView: ExampleSelectionMenuOverlayView?

    func presentCopyMenu(
        from richView: RichTextView,
        sourceRect: CGRect,
        copy: @escaping () -> Void,
        selectionDidEnd: @escaping () -> Void
    ) {
        presentSelectionMenu(
            from: richView,
            sourceRect: sourceRect,
            actions: [RichSelectionMenuAction(
                title: "Copy",
                image: UIImage(systemName: "doc.on.doc"),
                perform: copy
            )],
            selectionDidEnd: selectionDidEnd
        )
    }

    func presentSelectionMenu(
        from richView: RichTextView,
        sourceRect: CGRect,
        actions: [RichSelectionMenuAction],
        selectionDidEnd: @escaping () -> Void
    ) {
        dismissMenu()
        guard !actions.isEmpty else { return }
        guard let window = richView.window else {
            selectionDidEnd()
            return
        }

        let overlayView = ExampleSelectionMenuOverlayView(
            frame: window.bounds,
            actions: actions,
            shouldPassThrough: { [weak richView] point in
                richView?.isSelectionHandleTouch(atWindowPoint: point) == true
            },
            perform: { [weak self] action in
                action.perform()
                self?.dismissMenu()
                selectionDidEnd()
            },
            dismiss: { [weak self] in
                self?.dismissMenu()
                selectionDidEnd()
            }
        )
        overlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(overlayView)
        overlayView.present(from: richView.convert(sourceRect, to: window))
        self.overlayView = overlayView
    }

    func dismissCopyMenu(from richView: RichTextView) {
        dismissMenu()
    }

    private func dismissMenu() {
        overlayView?.removeFromSuperview()
        overlayView = nil
    }
}

private final class ExampleSelectionMenuOverlayView: UIView {
    private let shouldPassThrough: (CGPoint) -> Bool
    private let dismiss: () -> Void
    private let bubbleView = ExampleSelectionMenuBubbleView()

    private lazy var menuView: UIStackView = {
        let view = UIStackView()
        view.axis = .horizontal
        view.alignment = .fill
        view.distribution = .fillEqually
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "example.selectionMenu"
        return view
    }()

    init(
        frame: CGRect,
        actions: [RichSelectionMenuAction],
        shouldPassThrough: @escaping (CGPoint) -> Bool,
        perform: @escaping (RichSelectionMenuAction) -> Void,
        dismiss: @escaping () -> Void
    ) {
        self.shouldPassThrough = shouldPassThrough
        self.dismiss = dismiss
        super.init(frame: frame)

        backgroundColor = .clear
        addSubview(bubbleView)
        bubbleView.setContentView(menuView)
        actions.forEach { action in
            menuView.addArrangedSubview(ExampleSelectionMenuButton(action: action, perform: perform))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if bubbleView.frame.contains(point) {
            return super.hitTest(point, with: event)
        }
        let windowPoint = convert(point, to: window)
        return shouldPassThrough(windowPoint) ? nil : self
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        dismiss()
    }

    func present(from sourceRect: CGRect) {
        let itemWidth: CGFloat = 64
        let contentHeight: CGFloat = 64
        let horizontalInset: CGFloat = 16
        let verticalSpacing: CGFloat = 6
        let arrowHeight = ExampleSelectionMenuBubbleView.arrowSize.height
        let menuWidth = CGFloat(menuView.arrangedSubviews.count) * itemWidth
        let totalHeight = contentHeight + arrowHeight
        let centerX = min(
            max(sourceRect.midX, horizontalInset + menuWidth / 2),
            bounds.width - horizontalInset - menuWidth / 2
        )
        let safeTop = safeAreaInsets.top + verticalSpacing
        let proposedTop = sourceRect.minY - totalHeight - verticalSpacing
        let placesAbove = proposedTop >= safeTop
        let top = placesAbove
            ? proposedTop
            : min(sourceRect.maxY + verticalSpacing, bounds.height - safeAreaInsets.bottom - totalHeight)
        let bubbleFrame = CGRect(
            x: centerX - menuWidth / 2,
            y: top,
            width: menuWidth,
            height: totalHeight
        )
        bubbleView.frame = bubbleFrame
        bubbleView.configure(
            direction: placesAbove ? .up : .down,
            arrowCenterX: sourceRect.midX - bubbleFrame.minX
        )
    }
}

private final class ExampleSelectionMenuBubbleView: UIView {
    enum Direction {
        /// Bubble sits above the anchor with its arrow pointing down.
        case up
        /// Bubble sits below the anchor with its arrow pointing up.
        case down
    }

    static let arrowSize = CGSize(width: 20, height: 5.84)
    private static let cornerRadius: CGFloat = 12
    private static let bubbleColor = UIColor(white: 0.16, alpha: 1)

    private let shapeLayer = CAShapeLayer()
    private var contentView: UIView?
    private var direction: Direction = .up
    private var arrowCenterX: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        shapeLayer.fillColor = Self.bubbleColor.cgColor
        shapeLayer.shadowColor = UIColor.black.cgColor
        shapeLayer.shadowOpacity = 0.22
        shapeLayer.shadowRadius = 8
        shapeLayer.shadowOffset = CGSize(width: 0, height: 2)
        layer.addSublayer(shapeLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    func setContentView(_ view: UIView) {
        contentView?.removeFromSuperview()
        contentView = view
        addSubview(view)
    }

    func configure(direction: Direction, arrowCenterX: CGFloat) {
        self.direction = direction
        self.arrowCenterX = arrowCenterX
        setNeedsLayout()
        layoutIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let ah = Self.arrowSize.height
        let contentY: CGFloat = direction == .down ? ah : 0
        contentView?.frame = CGRect(x: 0, y: contentY, width: bounds.width, height: max(0, bounds.height - ah))
        shapeLayer.frame = bounds
        let path = buildBubblePath()
        shapeLayer.path = path.cgPath
        shapeLayer.shadowPath = path.cgPath
    }

    private func buildBubblePath() -> UIBezierPath {
        guard bounds.width > 0, bounds.height > Self.arrowSize.height else {
            return UIBezierPath(roundedRect: bounds, cornerRadius: Self.cornerRadius)
        }
        return direction == .down ? buildPathWithArrowOnTop() : buildPathWithArrowOnBottom()
    }

    private func clampedArrowCenterX(in width: CGFloat) -> CGFloat {
        let margin = Self.cornerRadius + Self.arrowSize.width / 2
        guard width > margin * 2 else { return width / 2 }
        return min(max(arrowCenterX, margin), width - margin)
    }

    private func buildPathWithArrowOnTop() -> UIBezierPath {
        let w = bounds.width
        let h = bounds.height
        let ah = Self.arrowSize.height
        let aw = Self.arrowSize.width
        let r = Self.cornerRadius
        let bodyRect = CGRect(x: 0, y: ah, width: w, height: h - ah)
        let lx = clampedArrowCenterX(in: w) - aw / 2
        let sx = aw / 20.0
        let sy = ah / 5.84
        func fx(_ x: CGFloat) -> CGFloat { lx + x * sx }
        func fy(_ y: CGFloat) -> CGFloat { (y - 4.16) * sy }

        let path = UIBezierPath()
        path.move(to: CGPoint(x: fx(0), y: fy(10)))
        path.addCurve(
            to: CGPoint(x: fx(5.670), y: fy(7.664)),
            controlPoint1: CGPoint(x: fx(2.374), y: fy(9.892)),
            controlPoint2: CGPoint(x: fx(4.264), y: fy(9.066))
        )
        path.addLine(to: CGPoint(x: fx(8.586), y: fy(4.747)))
        path.addCurve(
            to: CGPoint(x: fx(11.414), y: fy(4.747)),
            controlPoint1: CGPoint(x: fx(9.367), y: fy(3.966)),
            controlPoint2: CGPoint(x: fx(10.633), y: fy(3.966))
        )
        path.addLine(to: CGPoint(x: fx(14.324), y: fy(7.657)))
        path.addCurve(
            to: CGPoint(x: fx(20), y: fy(10)),
            controlPoint1: CGPoint(x: fx(15.824), y: fy(9.157)),
            controlPoint2: CGPoint(x: fx(17.878), y: fy(10.0))
        )
        path.addLine(to: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY + r),
            radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: true
        )
        path.addLine(to: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY - r))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.maxX - r, y: bodyRect.maxY - r),
            radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: true
        )
        path.addLine(to: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY - r),
            radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true
        )
        path.addLine(to: CGPoint(x: bodyRect.minX, y: bodyRect.minY + r))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.minX + r, y: bodyRect.minY + r),
            radius: r, startAngle: .pi, endAngle: -.pi / 2, clockwise: true
        )
        path.close()
        return path
    }

    private func buildPathWithArrowOnBottom() -> UIBezierPath {
        let w = bounds.width
        let h = bounds.height
        let ah = Self.arrowSize.height
        let aw = Self.arrowSize.width
        let r = Self.cornerRadius
        let bodyRect = CGRect(x: 0, y: 0, width: w, height: h - ah)
        let lx = clampedArrowCenterX(in: w) - aw / 2
        let sx = aw / 20.0
        let sy = ah / 5.84
        let baseY = bodyRect.maxY
        func fx(_ x: CGFloat) -> CGFloat { lx + x * sx }
        func fy(_ y: CGFloat) -> CGFloat { baseY + (10.0 - y) * sy }

        let path = UIBezierPath()
        path.move(to: CGPoint(x: bodyRect.minX + r, y: bodyRect.minY))
        path.addLine(to: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.maxX - r, y: bodyRect.minY + r),
            radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: true
        )
        path.addLine(to: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY - r))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.maxX - r, y: bodyRect.maxY - r),
            radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: true
        )
        path.addLine(to: CGPoint(x: fx(20), y: fy(10)))
        path.addCurve(
            to: CGPoint(x: fx(14.324), y: fy(7.657)),
            controlPoint1: CGPoint(x: fx(17.878), y: fy(10.0)),
            controlPoint2: CGPoint(x: fx(15.824), y: fy(9.157))
        )
        path.addLine(to: CGPoint(x: fx(11.414), y: fy(4.747)))
        path.addCurve(
            to: CGPoint(x: fx(8.586), y: fy(4.747)),
            controlPoint1: CGPoint(x: fx(10.633), y: fy(3.966)),
            controlPoint2: CGPoint(x: fx(9.367), y: fy(3.966))
        )
        path.addLine(to: CGPoint(x: fx(5.670), y: fy(7.664)))
        path.addCurve(
            to: CGPoint(x: fx(0.397), y: fy(9.990)),
            controlPoint1: CGPoint(x: fx(4.264), y: fy(9.066)),
            controlPoint2: CGPoint(x: fx(2.374), y: fy(9.892))
        )
        path.addLine(to: CGPoint(x: fx(0), y: fy(10)))
        path.addLine(to: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.minX + r, y: bodyRect.maxY - r),
            radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true
        )
        path.addLine(to: CGPoint(x: bodyRect.minX, y: bodyRect.minY + r))
        path.addArc(
            withCenter: CGPoint(x: bodyRect.minX + r, y: bodyRect.minY + r),
            radius: r, startAngle: .pi, endAngle: -.pi / 2, clockwise: true
        )
        path.close()
        return path
    }
}

private final class ExampleSelectionMenuButton: UIButton {
    private let action: RichSelectionMenuAction
    private let perform: (RichSelectionMenuAction) -> Void

    init(action: RichSelectionMenuAction, perform: @escaping (RichSelectionMenuAction) -> Void) {
        self.action = action
        self.perform = perform
        super.init(frame: .zero)

        var configuration = UIButton.Configuration.plain()
        configuration.image = action.image?.withRenderingMode(.alwaysTemplate)
        configuration.imagePlacement = .top
        configuration.imagePadding = 6
        configuration.title = action.title
        configuration.baseForegroundColor = .white
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .caption1)
            return attributes
        }
        self.configuration = configuration
        accessibilityIdentifier = "example.selectionMenu.\(action.title.lowercased())"
        addTarget(self, action: #selector(performAction), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    @objc private func performAction() {
        perform(action)
    }
}
