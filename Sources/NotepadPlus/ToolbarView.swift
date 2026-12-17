import AppKit

/// 툴바 버튼 하나. 윈도우식으로 마우스를 올리면 하늘색 테두리 상자가 생긴다.
final class ToolbarButton: NSView {
    let image: NSImage
    var action: () -> Void
    var isEnabled = true { didSet { if isEnabled != oldValue { needsDisplay = true } } }
    /// 켜고 끄는 버튼(줄 바꿈 등)이면 켜진 상태를 눌린 모양으로 보여 준다.
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true } } }
    private var hovering = false
    private var pressing = false

    init(image: NSImage, toolTip: String, action: @escaping () -> Void) {
        self.image = image
        self.action = action
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        self.toolTip = toolTip
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressing = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressing = pressing
        pressing = false
        needsDisplay = true
        if wasPressing, isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) {
            action()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 0.5, dy: 0.5)
        if isEnabled && (pressing || isOn) {
            Theme.buttonPressed.setFill()
            box.fill()
            Theme.buttonPressedBorder.setStroke()
            NSBezierPath(rect: box).stroke()
        } else if isEnabled && hovering {
            Theme.buttonHover.setFill()
            box.fill()
            Theme.buttonHoverBorder.setStroke()
            NSBezierPath(rect: box).stroke()
        }
        let s = image.size
        let r = NSRect(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2, width: s.width, height: s.height)
        image.draw(in: r.integral, from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.3,
                   respectFlipped: true, hints: nil)
    }
}

/// Notepad++처럼 탭 바 위에 있는 아이콘 툴바.
final class ToolbarView: NSView {
    static let height: CGFloat = 30
    private let stack = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        stack.orientation = .horizontal
        stack.spacing = 1
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @discardableResult
    func add(_ image: NSImage, _ toolTip: String, _ action: @escaping () -> Void) -> ToolbarButton {
        let b = ToolbarButton(image: image, toolTip: toolTip, action: action)
        stack.addArrangedSubview(b)
        return b
    }

    func addSeparator() {
        let v = SeparatorView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 9).isActive = true
        v.heightAnchor.constraint(equalToConstant: 22).isActive = true
        stack.addArrangedSubview(v)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.chrome.setFill()
        bounds.fill()
    }

    private final class SeparatorView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            Theme.chromeBorder.setFill()
            NSRect(x: 4, y: 2, width: 1, height: bounds.height - 4).fill()
        }
    }
}
